#!/usr/bin/env python3
"""Generate synthetic network operations logs and send them to Splunk HEC.

The data covers a fictional two-site network (site A with data center, site B branch,
remote access VPN) over the last N hours, with planted incidents for troubleshooting
exercises. See README.md for the scenarios and the answer key.

All names and addresses are reserved for documentation: example.com, example.net,
example.org and the RFC 5737 networks 192.0.2.0/24, 198.51.100.0/24, 203.0.113.0/24.

Standard library only. Examples:

    # Write to a file (no Splunk needed)
    python3 generate_network_logs.py --output events.ndjson

    # Send to Splunk HEC
    SPLUNK_HEC_TOKEN=... python3 generate_network_logs.py \
        --hec-url https://splunk.splunk.svc:8088 --insecure
"""

import argparse
import datetime as dt
import json
import math
import os
import random
import ssl
import sys
import time
import urllib.error
import urllib.request

MIN = 60
HOUR = 3600

# ---------------------------------------------------------------------------
# Topology
# ---------------------------------------------------------------------------

SITE_A_USERS = [f"192.0.2.{i}" for i in range(70, 127)]  # DHCP pool, VLAN 20
SITE_B_USERS = [f"198.51.100.{i}" for i in range(10, 121)]
VPN_POOL = [f"198.51.100.{i}" for i in range(130, 191)]
INTERNET = [f"203.0.113.{i}" for i in range(100, 251)]
SCANNERS = ["203.0.113.66", "203.0.113.67", "203.0.113.71", "203.0.113.89"]

DNS_A1, DNS_A2 = "192.0.2.10", "192.0.2.11"
FORWARDER_1, FORWARDER_2 = "203.0.113.53", "203.0.113.54"
FS_A1, APP_A1, MAIL_A1 = "192.0.2.20", "192.0.2.25", "192.0.2.30"
VPN_INSIDE, VPN_OUTSIDE = "192.0.2.200", "203.0.113.10"
ADMIN_WS = "192.0.2.220"

USERS = [f"user{n:03d}" for n in range(1, 81)]

INTERNAL_NAMES = {
    "app.corp.example.com": APP_A1,
    "fs.corp.example.com": FS_A1,
    "mail.corp.example.com": MAIL_A1,
    "intranet.corp.example.com": APP_A1,
}
EXTERNAL_NAMES = [
    "www.example.com", "api.example.com", "cdn.example.org", "updates.example.net",
    "login.example.com", "docs.example.org", "status.example.net", "files.example.com",
]

# device, interface, description, speed (Mbit/s), typical business-hours utilisation
INTERFACES = [
    ("rtr-a1", "Gi0/0/0", "Internet uplink", 1000, 0.35),
    ("rtr-a1", "Gi0/0/1", "WAN to site B (MPLS)", 1000, 0.30),
    ("rtr-a1", "Gi0/0/2", "to fw-a1 outside", 1000, 0.35),
    ("rtr-b1", "Gi0/0/1", "WAN to site A (MPLS)", 1000, 0.30),
    ("rtr-b1", "Gi0/0/2", "LAN site B", 1000, 0.25),
    ("fw-a1", "eth1/1", "outside", 1000, 0.35),
    ("fw-a1", "eth1/2", "inside users", 10000, 0.08),
    ("fw-a1", "eth1/3", "dmz", 1000, 0.10),
    ("fw-a1", "eth1/4", "wan-branch", 1000, 0.30),
    ("fw-a1", "eth1/5", "servers", 10000, 0.12),
    ("core-sw-a1", "Te1/1/1", "uplink fw-a1", 10000, 0.10),
    ("core-sw-a1", "Te1/1/2", "to core-sw-a2", 10000, 0.05),
    ("core-sw-a1", "Te1/1/3", "to acc-sw-a01", 10000, 0.06),
    ("core-sw-a1", "Te1/1/4", "to acc-sw-a03", 10000, 0.06),
    ("core-sw-a1", "Te1/1/5", "server farm", 10000, 0.15),
    ("core-sw-a2", "Te1/1/1", "uplink fw-a1", 10000, 0.04),
    ("core-sw-a2", "Te1/1/2", "to core-sw-a1", 10000, 0.05),
    ("core-sw-a2", "Te1/1/3", "to acc-sw-a02", 10000, 0.06),
    ("core-sw-a2", "Te1/1/4", "to acc-sw-a04", 10000, 0.05),
    ("vpn-gw-a1", "outside", "Internet, VPN termination", 1000, 0.12),
    ("vpn-gw-a1", "inside", "to fw-a1 dmz", 1000, 0.10),
]

# ---------------------------------------------------------------------------
# Scenario timing, in seconds before the end of the data
# ---------------------------------------------------------------------------

S1_CRC_START = 34 * HOUR          # rising CRC errors on rtr-b1 Gi0/0/1
S1_FLAP_START = 30 * HOUR         # link flaps, BGP resets, loss from site B
S1_FLAP_END = 29 * HOUR + 20 * MIN
S1_FIXED = 29 * HOUR + 15 * MIN   # optic replaced
S2_CHANGE = 20 * HOUR             # firewall rule 210 typo (ongoing)
S3_START = 12 * HOUR              # forwarder 203.0.113.53 stops answering
S3_END = 9 * HOUR
S4_START = 7 * HOUR               # DHCP starvation from acc-sw-a03 Gi1/0/17 (ongoing)
S5_UPGRADE = 48 * HOUR            # VPN gateway upgrade drops MSS clamping (ongoing)
N_MAINT = 55 * HOUR               # planned reload of core-sw-a2 (red herring)
N_BPDU = 60 * HOUR                # BPDU guard on acc-sw-a04 (red herring)


class Gen:
    def __init__(self, end, hours, seed):
        self.end = end
        self.start = end - hours * HOUR
        self.r = random.Random(seed)
        self.events = []

    # -- helpers -----------------------------------------------------------

    def t(self, before_end):
        """Absolute epoch for an offset before the end."""
        return self.end - before_end

    def in_range(self, ts):
        return self.start <= ts <= self.end

    def emit(self, ts, host, sourcetype, body):
        if not self.in_range(ts):
            return
        iso = dt.datetime.fromtimestamp(ts, dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%S.%f")[:-3] + "Z"
        self.events.append({
            "time": round(ts, 3),
            "host": host,
            "source": "netops-sample-generator",
            "sourcetype": sourcetype,
            "event": f"{iso} {host} {body}",
        })

    @staticmethod
    def load(ts):
        """Diurnal load factor 0.3 to 1.0, peak around 13:00 UTC."""
        h = (ts % 86400) / 3600.0
        if 7 <= h <= 19:
            return 0.3 + 0.7 * math.sin(math.pi * (h - 7) / 12)
        return 0.3

    def poisson_times(self, rate_per_min, start=None, end=None, diurnal=True):
        """Event times with a (diurnally modulated) rate."""
        ts = self.start if start is None else start
        end = self.end if end is None else end
        while True:
            rate = rate_per_min * (self.load(ts) if diurnal else 1.0)
            ts += self.r.expovariate(max(rate, 0.01) / 60.0)
            if ts >= end:
                return
            yield ts

    def sport(self):
        return self.r.randint(49152, 65535)

    def mac(self, prefix="00:50:56"):
        return prefix + ":" + ":".join(f"{self.r.randint(0, 255):02x}" for _ in range(3))

    # -- scenario state ----------------------------------------------------

    def s1_flapping(self, ts):
        return self.t(S1_FLAP_START) <= ts < self.t(S1_FLAP_END)

    def s2_active(self, ts):
        return ts >= self.t(S2_CHANGE)

    def s3_active(self, ts):
        return self.t(S3_START) <= ts < self.t(S3_END)

    def s5_active(self, ts):
        return ts >= self.t(S5_UPGRADE)

    # -- firewall ----------------------------------------------------------

    def fw(self, ts, action, rule_id, rule_name, src_zone, dst_zone, src, sport, dst, dport,
           proto, app, sent=0, recv=0, dur=0, reason=None, extra=""):
        if reason is None:
            reason = "policy-deny" if action == "deny" else self.r.choice(
                ["tcp-fin", "tcp-fin", "tcp-fin", "tcp-rst-from-server", "aged-out"])
        body = (f"traffic action={action} rule_id={rule_id} rule_name={rule_name} "
                f"src_zone={src_zone} dst_zone={dst_zone} src_ip={src} src_port={sport} "
                f"dst_ip={dst} dst_port={dport} proto={proto} app={app} bytes_sent={sent} "
                f"bytes_recv={recv} duration_ms={dur} session_end_reason={reason}{extra}")
        self.emit(ts, "fw-a1", "netops:fw:traffic", body)

    def gen_firewall(self):
        r = self.r
        # Site A users to the internet.
        for ts in self.poisson_times(14):
            app, port = r.choice([("ssl", 443)] * 8 + [("web-browsing", 80), ("quic", 443)])
            proto = "udp" if app == "quic" else "tcp"
            self.fw(ts, "allow", 300, "users-to-internet", "inside", "outside",
                    r.choice(SITE_A_USERS), self.sport(), r.choice(INTERNET), port, proto, app,
                    r.randint(400, 6000), int(r.lognormvariate(10, 1.3)), r.randint(40, 30000))

        # Site B users to servers in site A (through the WAN, fw-a1 wan-branch zone).
        for ts in self.poisson_times(10):
            flapping = self.s1_flapping(ts)
            if flapping and r.random() < 0.5:
                continue  # half the sessions never make it during the flaps
            src = r.choice(SITE_B_USERS)
            kind = r.random()
            if kind < 0.45:
                dst, dport, app, rule = APP_A1, 8443, "ssl", (210, "branch-to-app")
            elif kind < 0.52:
                dst, dport, app, rule = APP_A1, 8080, "web-browsing", (210, "branch-to-app")
            elif kind < 0.82:
                dst, dport, app, rule = FS_A1, 445, "ms-ds-smb", (200, "branch-to-servers")
            else:
                dst, dport, app, rule = MAIL_A1, 443, "ssl", (200, "branch-to-servers")
            if rule[0] == 210 and self.s2_active(ts):
                # Rule 210 now only allows tcp/8433: both 8443 and 8080 hit the default deny.
                self.fw(ts, "deny", 999, "default-deny", "wan-branch", "servers", src,
                        self.sport(), dst, dport, "tcp", "incomplete")
                continue
            reason = "tcp-rst-from-client" if flapping else None
            self.fw(ts, "allow", rule[0], rule[1], "wan-branch", "servers", src, self.sport(),
                    dst, dport, "tcp", app, r.randint(500, 9000), int(r.lognormvariate(10.5, 1.2)),
                    r.randint(50, 60000), reason=reason)

        # VPN clients to servers (through the DMZ).
        for ts in self.poisson_times(4):
            dst, dport, app = r.choice([(APP_A1, 8443, "ssl"), (FS_A1, 445, "ms-ds-smb"),
                                        (MAIL_A1, 443, "ssl")])
            recv = int(r.lognormvariate(10.5, 1.2))
            reason = None
            if self.s5_active(ts) and recv > 20000 and r.random() < 0.7:
                # Large responses stall: sessions age out with little data received.
                recv, reason = r.randint(9000, 16000), "aged-out"
            self.fw(ts, "allow", 220, "vpn-to-servers", "dmz", "servers", r.choice(VPN_POOL),
                    self.sport(), dst, dport, "tcp", app, r.randint(400, 5000), recv,
                    r.randint(80, 90000), reason=reason)

        # ICMP "fragmentation needed" from the VPN gateway to servers, dropped by rule 120.
        # Only appears once large segments reach the gateway (after the upgrade).
        for ts in self.poisson_times(3, start=self.t(S5_UPGRADE)):
            self.fw(ts, "deny", 120, "deny-icmp-dmz-to-servers", "dmz", "servers", VPN_INSIDE,
                    0, r.choice([APP_A1, APP_A1, FS_A1, MAIL_A1]), 0, "icmp", "icmp",
                    extra=" icmp_type=3 icmp_code=4")
        # A little benign ICMP echo from the DMZ before and after (monitoring).
        for ts in self.poisson_times(0.05, diurnal=False):
            self.fw(ts, "deny", 120, "deny-icmp-dmz-to-servers", "dmz", "servers", VPN_INSIDE,
                    0, APP_A1, 0, "icmp", "ping", extra=" icmp_type=8 icmp_code=0")

        # DNS resolvers to their forwarders.
        for ts in self.poisson_times(6):
            src, dst = r.choice([(DNS_A1, FORWARDER_2), (DNS_A1, FORWARDER_2),
                                 (DNS_A1, FORWARDER_1), (DNS_A2, FORWARDER_1),
                                 (DNS_A2, FORWARDER_1)])
            if dst == FORWARDER_1 and self.s3_active(ts):
                self.fw(ts, "allow", 100, "dns-forwarders", "servers", "outside", src,
                        self.sport(), dst, 53, "udp", "dns", r.randint(60, 120), 0, 30000,
                        reason="aged-out")
            else:
                self.fw(ts, "allow", 100, "dns-forwarders", "servers", "outside", src,
                        self.sport(), dst, 53, "udp", "dns", r.randint(60, 120),
                        r.randint(80, 500), r.randint(8, 60))

        # VPN IKE and SSL from the internet to the gateway.
        for ts in self.poisson_times(1.5):
            self.fw(ts, "allow", 50, "vpn-ingress", "outside", "dmz", r.choice(INTERNET),
                    self.sport(), VPN_OUTSIDE, r.choice([443, 443, 4500]),
                    "tcp" if r.random() < 0.7 else "udp", "ssl", r.randint(2000, 40000),
                    r.randint(2000, 400000), r.randint(1000, 600000))

        # Internet scanners (noise).
        for ts in self.poisson_times(1.2, diurnal=False):
            self.fw(ts, "deny", 999, "default-deny", "outside", "dmz", r.choice(SCANNERS),
                    self.sport(), VPN_OUTSIDE, r.choice([22, 23, 3389, 445, 8080, 5900]), "tcp",
                    "incomplete")

    def gen_fw_config(self):
        changes = [
            (50 * HOUR, "netadmin1", "C1031", "add", "address-object", "name=srv-backup-a1",
             "field=ip old_value=- new_value=192.0.2.40", "new backup server"),
            (40 * HOUR + 12 * MIN, "netadmin1", "C1035", "modify", "security-rule",
             "rule_id=300 rule_name=users-to-internet", "field=log_setting old_value=log-end "
             "new_value=log-start-end", "troubleshooting proxy issue"),
            (S2_CHANGE, "netadmin2", "C1042", "modify", "security-rule",
             "rule_id=210 rule_name=branch-to-app", 'field=dst_port old_value="8443,8080" '
             'new_value="8433"', "remove legacy port 8080 after app migration"),
            (3 * HOUR + 40 * MIN, "netadmin1", "C1046", "add", "address-object",
             "name=partner-sftp", "field=ip old_value=- new_value=203.0.113.140",
             "partner file transfer"),
        ]
        for before, admin, chg, action, otype, obj, field, comment in changes:
            ts = self.t(before)
            self.emit(ts - 5 * MIN, "fw-a1", "netops:syslog",
                      f"facility=SEC_LOGIN severity=5 mnemonic=LOGIN_SUCCESS user={admin} "
                      f'src_ip={ADMIN_WS} msg="Login success for {admin} from {ADMIN_WS} (ssh)"')
            self.emit(ts, "fw-a1", "netops:fw:config",
                      f"config admin={admin} client_ip={ADMIN_WS} change_id={chg} action={action} "
                      f'object_type={otype} {obj} {field} comment="{comment}" result=committed')

    # -- device syslog -----------------------------------------------------

    def sys(self, ts, host, facility, sev, mnem, msg, extra=""):
        self.emit(ts, host, "netops:syslog",
                  f'facility={facility} severity={sev} mnemonic={mnem}{extra} msg="{msg}"')

    def link(self, ts, host, ifname, state):
        self.sys(ts, host, "LINK", 3, "UPDOWN", f"Interface {ifname}, changed state to {state}",
                 f" interface={ifname} state={state}")
        self.sys(ts + 1, host, "LINEPROTO", 5, "UPDOWN",
                 f"Line protocol on Interface {ifname}, changed state to {state}",
                 f" interface={ifname} state={state}")

    def gen_syslog(self):
        r = self.r
        # S1: CRC warnings, then flaps with BGP and BFD resets, then optic replacement.
        for ts in self.poisson_times(0.08, start=self.t(S1_CRC_START), end=self.t(S1_FLAP_START),
                                     diurnal=False):
            self.sys(ts, "rtr-b1", "INTERFACE", 4, "CRC_THRESHOLD",
                     "Input CRC errors above threshold on GigabitEthernet0/0/1",
                     " interface=Gi0/0/1")
        ts = self.t(S1_FLAP_START)
        while ts < self.t(S1_FLAP_END):
            self.link(ts, "rtr-b1", "Gi0/0/1", "down")
            self.sys(ts + 1, "rtr-b1", "BFD", 4, "SESSION_DOWN",
                     "BFD session to 198.51.100.193 down, reason: detect timer expired",
                     " neighbor=198.51.100.193")
            self.sys(ts + 2, "rtr-b1", "BGP", 5, "ADJCHANGE",
                     "neighbor 198.51.100.193 Down BFD adjacency down",
                     " neighbor=198.51.100.193 state=Down")
            self.sys(ts + 2.5, "rtr-a1", "BGP", 5, "ADJCHANGE",
                     "neighbor 198.51.100.194 Down Hold timer expired",
                     " neighbor=198.51.100.194 state=Down")
            down = r.randint(8, 70)
            self.link(ts + down, "rtr-b1", "Gi0/0/1", "up")
            self.sys(ts + down + 25, "rtr-b1", "BGP", 5, "ADJCHANGE", "neighbor 198.51.100.193 Up",
                     " neighbor=198.51.100.193 state=Up")
            self.sys(ts + down + 26, "rtr-a1", "BGP", 5, "ADJCHANGE", "neighbor 198.51.100.194 Up",
                     " neighbor=198.51.100.194 state=Up")
            ts += down + r.randint(90, 420)
        fix = self.t(S1_FIXED)
        self.sys(fix - 6 * MIN, "rtr-b1", "SEC_LOGIN", 5, "LOGIN_SUCCESS",
                 "Login success for netadmin1 from 192.0.2.220 (ssh)", " user=netadmin1")
        self.sys(fix - 4 * MIN, "rtr-b1", "SYS", 5, "CONFIG_I",
                 "Configured from console by netadmin1: interface Gi0/0/1 shutdown",
                 " user=netadmin1")
        self.link(fix - 4 * MIN, "rtr-b1", "Gi0/0/1", "administratively down")
        self.sys(fix - 3 * MIN, "rtr-b1", "TRANSCEIVER", 6, "REMOVED",
                 "Transceiver module removed from GigabitEthernet0/0/1", " interface=Gi0/0/1")
        self.sys(fix - 1 * MIN, "rtr-b1", "TRANSCEIVER", 6, "INSERTED",
                 "Transceiver module inserted in GigabitEthernet0/0/1 (1000BASE-LX)",
                 " interface=Gi0/0/1")
        self.sys(fix, "rtr-b1", "SYS", 5, "CONFIG_I",
                 "Configured from console by netadmin1: interface Gi0/0/1 no shutdown",
                 " user=netadmin1")
        self.link(fix + 2, "rtr-b1", "Gi0/0/1", "up")
        self.sys(fix + 30, "rtr-b1", "BGP", 5, "ADJCHANGE", "neighbor 198.51.100.193 Up",
                 " neighbor=198.51.100.193 state=Up")

        # S4: device plugged into acc-sw-a03 Gi1/0/17 just before the starvation starts.
        self.link(self.t(S4_START) - 2 * MIN, "acc-sw-a03", "Gi1/0/17", "up")
        self.sys(self.t(S4_START) + 1 * MIN, "acc-sw-a03", "SW_MATM", 4, "MAC_THRESHOLD",
                 "Host count on Gi1/0/17 exceeds 50 learned MAC addresses in VLAN 20",
                 " interface=Gi1/0/17 vlan=20")

        # S5: VPN gateway upgrade with a skipped MSS setting.
        up = self.t(S5_UPGRADE)
        self.emit(up - 10 * MIN, "vpn-gw-a1", "netops:vpn",
                  "event=system_upgrade_start from_version=9.1.4 to_version=9.2.1 user=netadmin1 "
                  "change_id=C1033")
        self.emit(up - 6 * MIN, "vpn-gw-a1", "netops:vpn", "event=reboot reason=upgrade")
        self.emit(up - 2 * MIN, "vpn-gw-a1", "netops:vpn",
                  "event=config_migrated version=9.2.1 items=214 warnings=1")
        self.emit(up - 2 * MIN + 1, "vpn-gw-a1", "netops:vpn",
                  'event=config_warning item=183 msg="setting \'ip tcp adjust-mss 1360\' on '
                  'interface tunnel-pool is not supported in 9.2 syntax, skipped"')
        self.emit(up, "vpn-gw-a1", "netops:vpn",
                  "event=system_upgrade_complete version=9.2.1 result=success")

        # Red herring: planned reload of core-sw-a2 with VRRP failover.
        m = self.t(N_MAINT)
        self.sys(m, "core-sw-a2", "SYS", 5, "RELOAD", "Reload requested by netadmin1, reason: "
                 "planned maintenance C1037", " user=netadmin1 change_id=C1037")
        for ifname in ("Te1/1/1", "Te1/1/3", "Te1/1/4"):
            self.link(m + 5, "core-sw-a1" if ifname == "Te1/1/1" else "core-sw-a2", ifname, "down")
        self.link(m + 5, "core-sw-a1", "Te1/1/2", "down")
        self.sys(m + 6, "core-sw-a1", "VRRP", 6, "STATECHANGE", "Vlan20 Grp 20 state Backup -> Master",
                 " vlan=20 state=Master")
        self.link(m + 7 * MIN, "core-sw-a1", "Te1/1/2", "up")
        self.sys(m + 8 * MIN, "core-sw-a1", "VRRP", 6, "STATECHANGE",
                 "Vlan20 Grp 20 state Master -> Backup", " vlan=20 state=Backup")

        # Red herring: BPDU guard on an unused port.
        b = self.t(N_BPDU)
        self.sys(b, "acc-sw-a04", "SPANTREE", 2, "BLOCK_BPDUGUARD",
                 "Received BPDU on port Gi1/0/40 with BPDU Guard enabled. Disabling port.",
                 " interface=Gi1/0/40")
        self.sys(b + 1, "acc-sw-a04", "PM", 4, "ERR_DISABLE",
                 "bpduguard error detected on Gi1/0/40, putting Gi1/0/40 in err-disable state",
                 " interface=Gi1/0/40")

        # Noise: STP topology changes, admin logins, NTP, config saves.
        for ts in self.poisson_times(0.004, diurnal=False):
            self.sys(ts, "acc-sw-a02", "SPANTREE", 5, "TOPOTRAP",
                     "Topology Change Trap for vlan 20 on port Gi1/0/48", " vlan=20")
        for ts in self.poisson_times(0.01):
            host = r.choice(["core-sw-a1", "core-sw-a2", "rtr-a1", "rtr-b1", "acc-sw-a01",
                             "acc-sw-a02", "acc-sw-a03", "acc-sw-a04"])
            admin = r.choice(["netadmin1", "netadmin2", "svc-backup"])
            self.sys(ts, host, "SEC_LOGIN", 5, "LOGIN_SUCCESS",
                     f"Login success for {admin} from {ADMIN_WS} (ssh)", f" user={admin}")
        for ts in self.poisson_times(0.003, diurnal=False):
            self.sys(ts, r.choice(["rtr-a1", "rtr-b1"]), "NTP", 5, "PEERSYNC",
                     "NTP synced to peer 192.0.2.10")

    # -- interface counters --------------------------------------------------

    def gen_snmp(self):
        r = self.r
        step = 5 * MIN
        first = self.start - (self.start % step) + step
        for dev, ifname, desc, speed, util in INTERFACES:
            ts = first
            while ts <= self.end:
                load = self.load(ts)
                u = max(0.002, util * load * r.uniform(0.8, 1.2))
                status, in_err, crc, discards = "up", 0, 0, 0
                if r.random() < 0.002:
                    in_err = crc = r.randint(1, 3)
                if dev in ("rtr-b1", "rtr-a1") and ifname == "Gi0/0/1":
                    if self.t(S1_CRC_START) <= ts < self.t(S1_FLAP_START):
                        progress = (ts - self.t(S1_CRC_START)) / (S1_CRC_START - S1_FLAP_START)
                        crc = int(5 + 300 * progress ** 2 * r.uniform(0.7, 1.3))
                        in_err = crc
                    elif self.t(S1_FLAP_START) <= ts < self.t(S1_FIXED):
                        crc = r.randint(400, 3000)
                        in_err = crc + r.randint(0, 50)
                        u *= 0.5
                        if r.random() < 0.3:
                            status = "down"
                    if dev == "rtr-a1":
                        crc = in_err = 0  # errors are received on the site B side only
                if dev == "vpn-gw-a1" and ifname == "inside" and self.s5_active(ts):
                    discards = int(r.randint(150, 600) * load + 20)
                in_bps = int(speed * 1e6 * u)
                out_bps = int(in_bps * r.uniform(0.2, 0.6))
                self.emit(ts, dev, "netops:snmp:interface",
                          f'interface={ifname} description="{desc}" oper_status={status} '
                          f"speed_mbps={speed} in_bps={in_bps} out_bps={out_bps} "
                          f"in_util_pct={u * 100:.1f} in_errors={in_err} in_crc_errors={crc} "
                          f"out_discards={discards} interval_s=300")
                ts += step

    # -- DNS -----------------------------------------------------------------

    def gen_dns(self):
        r = self.r
        for ts in self.poisson_times(30):
            if r.random() < 0.6:
                client = r.choice(SITE_A_USERS)
                resolver = DNS_A1 if r.random() < 0.7 else DNS_A2
            else:
                client = r.choice(SITE_B_USERS + VPN_POOL)
                resolver = DNS_A1 if r.random() < 0.5 else DNS_A2
            rname = "dns-a1" if resolver == DNS_A1 else "dns-a2"
            p = r.random()
            if p < 0.35:
                q = r.choice(list(INTERNAL_NAMES))
                fields = (f"query={q} qtype=A rcode=NOERROR answer={INTERNAL_NAMES[q]} "
                          f"response_ms={r.randint(0, 2)} cache=authoritative upstream=-")
            elif p < 0.40:
                q = r.choice(["wpad.corp.example.com", "isatap.corp.example.com",
                              "printer-3f.corp.example.com"])
                fields = (f"query={q} qtype=A rcode=NXDOMAIN response_ms={r.randint(0, 2)} "
                          "cache=authoritative upstream=-")
            else:
                q = r.choice(EXTERNAL_NAMES)
                qtype = r.choice(["A", "A", "A", "AAAA", "HTTPS"])
                if r.random() < 0.65:
                    fields = (f"query={q} qtype={qtype} rcode=NOERROR response_ms={r.randint(0, 2)} "
                              "cache=hit upstream=-")
                elif resolver == DNS_A2:
                    # dns-a2 has a single forwarder.
                    if self.s3_active(ts):
                        fields = (f"query={q} qtype={qtype} rcode=SERVFAIL "
                                  f"response_ms={r.randint(4000, 5100)} cache=miss "
                                  f"upstream={FORWARDER_1} upstream_status=timeout")
                    else:
                        fields = (f"query={q} qtype={qtype} rcode=NOERROR "
                                  f"response_ms={r.randint(12, 60)} cache=miss "
                                  f"upstream={FORWARDER_1} upstream_status=ok")
                else:
                    # dns-a1 forwards to 203.0.113.54, then 203.0.113.53.
                    up = FORWARDER_2 if r.random() < 0.8 else FORWARDER_1
                    if up == FORWARDER_1 and self.s3_active(ts):
                        fields = (f"query={q} qtype={qtype} rcode=NOERROR "
                                  f"response_ms={r.randint(1010, 1090)} cache=miss "
                                  f"upstream={FORWARDER_2} upstream_status=ok "
                                  f"retried_from={FORWARDER_1}")
                    else:
                        fields = (f"query={q} qtype={qtype} rcode=NOERROR "
                                  f"response_ms={r.randint(10, 55)} cache=miss "
                                  f"upstream={up} upstream_status=ok")
            self.emit(ts, rname, "netops:dns", f"resolver={rname} client_ip={client} {fields}")

    # -- DHCP ----------------------------------------------------------------

    def dhcp(self, ts, msg, mac, extra=""):
        self.emit(ts, "dhcp-a1", "netops:dhcp",
                  f"server=dhcp-a1 scope=192.0.2.64/26 msg_type={msg} client_mac={mac}{extra}")

    def gen_dhcp(self):
        r = self.r
        pool = list(SITE_A_USERS)  # 57 addresses
        r.shuffle(pool)
        leased = {}                # ip -> mac
        circuits = [f"acc-sw-a0{n}:Gi1/0/{p}" for n in (1, 2, 3, 4) for p in range(1, 41)]
        clients = {}               # mac -> (ip, circuit)
        for _ in range(38):  # 38 of 57 addresses held by permanent clients
            mac, ip = self.mac("00:1b:21"), pool.pop()
            leased[ip] = mac
            clients[mac] = (ip, r.choice(circuits))

        s4 = self.t(S4_START)
        timeline = []
        # Renewals every ~12 h per client (half of the 24 h lease).
        for mac in clients:
            ts = self.start + r.uniform(0, 12 * HOUR)
            while ts < self.end:
                timeline.append((ts, "renew", mac))
                ts += 12 * HOUR + r.uniform(-600, 600)
        # Transient devices (laptops, phones) during business hours; they release on leaving.
        for ts in self.poisson_times(0.04):
            mac = self.mac("00:1b:21")
            timeline.append((ts, "new", mac))
            timeline.append((ts + r.uniform(1 * HOUR, 8 * HOUR), "release", mac))
        # Starvation burst, then a steady trickle.
        ts = s4
        while ts < s4 + 6 * MIN:
            timeline.append((ts, "rogue", self.mac("02:1a:7e")))
            ts += r.uniform(0.5, 4)
        while ts < self.end:
            timeline.append((ts, "rogue", self.mac("02:1a:7e")))
            ts += r.uniform(5, 15)
        timeline.sort(key=lambda e: e[0])

        for ts, kind, mac in timeline:
            if not self.in_range(ts):
                continue
            if kind == "renew":
                ip, circ = clients[mac]
                self.dhcp(ts, "DHCPREQUEST", mac, f" requested_ip={ip} circuit_id={circ}")
                self.dhcp(ts + 0.01, "DHCPACK", mac, f" leased_ip={ip} lease_s=86400 circuit_id={circ}")
            elif kind == "release":
                ip = next((i for i, m in leased.items() if m == mac), None)
                if ip:
                    del leased[ip]
                    pool.append(ip)
                    self.dhcp(ts, "DHCPRELEASE", mac, f" leased_ip={ip}")
            else:
                circ = "acc-sw-a03:Gi1/0/17" if kind == "rogue" else r.choice(circuits)
                self.dhcp(ts, "DHCPDISCOVER", mac, f" circuit_id={circ}")
                if pool:
                    ip = pool.pop()
                    leased[ip] = mac
                    self.dhcp(ts + 0.01, "DHCPOFFER", mac, f" offered_ip={ip} circuit_id={circ}")
                    self.dhcp(ts + 0.05, "DHCPREQUEST", mac, f" requested_ip={ip} circuit_id={circ}")
                    self.dhcp(ts + 0.06, "DHCPACK", mac,
                              f" leased_ip={ip} lease_s=86400 circuit_id={circ}")
                else:
                    # Real clients retry with back-off; the rogue device uses new MACs instead.
                    for delay in ((0,) if kind == "rogue" else (0, 4, 12, 28, 60)):
                        if delay:
                            self.dhcp(ts + delay, "DHCPDISCOVER", mac, f" circuit_id={circ}")
                        self.dhcp(ts + delay + 0.01, "NO_OFFER", mac,
                                  f' circuit_id={circ} reason="no free leases in scope 192.0.2.64/26"')
            free = len(pool)
            if kind in ("new", "rogue") and free in (5, 0) and not getattr(self, f"_warn{free}", False):
                setattr(self, f"_warn{free}", True)
                self.emit(ts + 0.1, "dhcp-a1", "netops:dhcp",
                          f"server=dhcp-a1 scope=192.0.2.64/26 msg_type=SCOPE_WARNING "
                          f"free_addresses={free} total_addresses=57")

    # -- VPN -----------------------------------------------------------------

    def gen_vpn(self):
        r = self.r
        for ts in self.poisson_times(0.9):
            user = r.choice(USERS)
            assigned = r.choice(VPN_POOL)
            public = r.choice(INTERNET)
            after = self.s5_active(ts)
            dur = int(r.lognormvariate(8.2, 0.9)) if not after else int(r.lognormvariate(6.8, 0.8))
            b_in = int(r.lognormvariate(16, 1.2)) if not after else int(r.lognormvariate(13, 1.0))
            b_out = int(r.lognormvariate(14, 1.0))
            reason = r.choice(["user-logout", "user-logout", "idle-timeout"])
            if after and r.random() < 0.5:
                reason = "user-logout"
            self.emit(ts, "vpn-gw-a1", "netops:vpn",
                      f"event=session_start user={user} client_public_ip={public} "
                      f"assigned_ip={assigned} tunnel=ssl-vpn client_version=5.4.2")
            self.emit(ts + dur, "vpn-gw-a1", "netops:vpn",
                      f"event=session_end user={user} assigned_ip={assigned} duration_s={dur} "
                      f"bytes_in={b_in} bytes_out={b_out} reason={reason}")
        # Rate-limited drop messages after the upgrade.
        for ts in self.poisson_times(2, start=self.t(S5_UPGRADE)):
            self.emit(ts, "vpn-gw-a1", "netops:vpn",
                      f"event=packet_drop reason=frag-needed-df-set size={r.choice([1438, 1440, 1460, 1500])} "
                      f"tunnel_mtu=1400 src_ip={r.choice([APP_A1, FS_A1, MAIL_A1])} "
                      f"dst_ip={r.choice(VPN_POOL)} repeated={r.randint(3, 60)} icmp_sent=true")

    # -- synthetic probes ----------------------------------------------------

    def gen_probes(self):
        r = self.r
        step = MIN
        ts = self.start - (self.start % step) + step
        while ts <= self.end:
            flap = self.s1_flapping(ts)
            for target, kind, port in (("app.corp.example.com", "https", 8443),
                                       ("fs.corp.example.com", "tcp", 445),
                                       (DNS_A1, "icmp", 0)):
                status, lat, loss = "ok", round(r.uniform(9, 14), 1), 0
                if flap:
                    loss = r.choice([0, 0, 10, 20, 40, 60, 100])
                    lat = round(r.uniform(15, 250), 1)
                    if loss == 100 or (kind != "icmp" and r.random() < loss / 100 + 0.1):
                        status = "timeout"
                if kind == "https" and self.s2_active(ts):
                    status, lat = "timeout", 5000.0
                if status == "timeout" and kind != "icmp":
                    lat = 5000.0
                extra = f" port={port}" if port else f" loss_pct={loss}"
                self.emit(ts + r.uniform(0, 2), "probe-b1", "netops:probe",
                          f"probe=probe-b1 site=B target={target} type={kind}{extra} "
                          f"status={status} latency_ms={lat}")
            # Control probe from site A to the same application.
            self.emit(ts + r.uniform(0, 2), "probe-a1", "netops:probe",
                      f"probe=probe-a1 site=A target=app.corp.example.com type=https port=8443 "
                      f"status=ok latency_ms={round(r.uniform(1, 3), 1)}")
            ts += step

    def generate(self):
        self.gen_firewall()
        self.gen_fw_config()
        self.gen_syslog()
        self.gen_snmp()
        self.gen_dns()
        self.gen_dhcp()
        self.gen_vpn()
        self.gen_probes()
        self.events.sort(key=lambda e: e["time"])
        return self.events


def send(events, url, token, index, insecure, batch):
    ctx = ssl.create_default_context()
    if insecure:
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
    endpoint = url.rstrip("/") + "/services/collector/event"
    for i in range(0, len(events), batch):
        chunk = events[i:i + batch]
        data = "\n".join(json.dumps(dict(e, index=index)) for e in chunk).encode()
        for attempt in range(6):
            req = urllib.request.Request(endpoint, data=data, method="POST", headers={
                "Authorization": f"Splunk {token}", "Content-Type": "application/json"})
            try:
                with urllib.request.urlopen(req, context=ctx, timeout=60) as resp:
                    body = json.loads(resp.read() or b"{}")
                    if body.get("code", 0) != 0:
                        raise RuntimeError(f"HEC error: {body}")
                break
            except (urllib.error.URLError, ConnectionError) as exc:
                code = getattr(exc, "code", None)
                if code in (400, 401, 403):
                    sys.exit(f"HEC rejected the request ({code}): {exc.read().decode()}")
                if attempt == 5:
                    raise
                time.sleep(2 ** attempt)
        if (i // batch) % 20 == 0:
            print(f"sent {i + len(chunk)}/{len(events)}", file=sys.stderr)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--hours", type=int, default=72, help="hours of data to generate (min 60)")
    ap.add_argument("--end", help="end time, ISO 8601 UTC (default: now)")
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--output", help="write NDJSON to this file ('-' for stdout) instead of HEC")
    ap.add_argument("--hec-url", default=os.environ.get("SPLUNK_HEC_URL"))
    ap.add_argument("--index", default=os.environ.get("SPLUNK_INDEX", "netops"))
    ap.add_argument("--insecure", action="store_true",
                    default=os.environ.get("SPLUNK_HEC_INSECURE", "").lower() == "true",
                    help="do not verify the HEC certificate (self-signed test instances only)")
    ap.add_argument("--batch", type=int, default=1000)
    args = ap.parse_args()

    if args.hours < 60:
        ap.error("--hours must be at least 60 so that all scenarios are included")
    end = (dt.datetime.fromisoformat(args.end.replace("Z", "+00:00")).timestamp()
           if args.end else time.time())
    end = float(int(end) - int(end) % 60)

    events = Gen(end, args.hours, args.seed).generate()
    counts = {}
    for e in events:
        counts[e["sourcetype"]] = counts.get(e["sourcetype"], 0) + 1
    size = sum(len(e["event"]) for e in events)
    print(f"generated {len(events)} events, {size / 1e6:.1f} MB raw, end "
          f"{dt.datetime.fromtimestamp(end, dt.timezone.utc).isoformat()}", file=sys.stderr)
    for st, n in sorted(counts.items()):
        print(f"  {st:24} {n}", file=sys.stderr)

    if args.output:
        out = sys.stdout if args.output == "-" else open(args.output, "w", encoding="utf-8")
        for e in events:
            out.write(json.dumps(dict(e, index=args.index)) + "\n")
        if out is not sys.stdout:
            out.close()
        return
    token = os.environ.get("SPLUNK_HEC_TOKEN")
    if not args.hec_url or not token:
        ap.error("set --hec-url (or SPLUNK_HEC_URL) and SPLUNK_HEC_TOKEN, or use --output")
    send(events, args.hec_url, token, args.index, args.insecure, args.batch)
    print("done", file=sys.stderr)


if __name__ == "__main__":
    main()
