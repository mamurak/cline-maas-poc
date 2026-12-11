# Network troubleshooting samples

Synthetic network operations data for the network troubleshooting use case: a coding agent
(for example Cline with a model served through Models as a Service) investigates network
problems by querying Splunk through the Splunk MCP Server.

The data is **synthetic**. It uses reserved names and addresses only (`example.com`,
`example.net`, `example.org`, RFC 5737 networks `192.0.2.0/24`, `198.51.100.0/24`,
`203.0.113.0/24`). Five incidents are planted in it, with distractors around them. This file is
the answer key: do not give it to the agent.

| File | Content |
| --- | --- |
| `generate_network_logs.py` | Generator, Python standard library only. Sends to Splunk HEC or writes NDJSON |
| `load-job.yaml`, `kustomization.yaml` | Job that runs the generator against the dev Splunk instance in [`dev/splunk/`](../../dev/splunk/) |
| `prompts/NT-1.txt` to `prompts/NT-5.txt` | The exact prompts given to the agent, one per scenario: a neutral instruction plus the user report |
| `prompts/smoke.txt` | Connection test: list the Splunk tools and the data available |
| `run-cline-scenarios.sh` | Runs the prompts with the Cline CLI, one after another, and keeps the transcripts |

## Load the data

Into the dev Splunk instance (namespace `splunk`, Secret `splunk-credentials` with the HEC
token):

```bash
oc apply -k samples/network-troubleshooting
oc wait --for=condition=complete job/netops-sample-load -n splunk --timeout=10m
oc logs job/netops-sample-load -n splunk
```

The Job generates 72 hours of data ending at the time it runs (about 207,000 events, 46 MB raw)
into the index `netops`, and takes about a minute. All scenario times below are relative to that
end time, written T-30h and so on. Times in the data are UTC; business hours peak around 13:00
UTC.

To another Splunk instance, or to a file:

```bash
python3 generate_network_logs.py --output events.ndjson          # no Splunk needed
SPLUNK_HEC_TOKEN=... python3 generate_network_logs.py --hec-url https://<splunk-host>:8088
```

The output is deterministic for a given `--seed` and `--end`.

### Reload

Loading again adds a second copy. The scenarios are relative to load time, so reload when the
data gets old: the "ongoing" incidents and phrases like "the last few hours" only match
right after loading. Remove and recreate the index first. (`| delete` only hides events: the
index statistics, which the MCP tool `splunk_get_indexes` reports, still count them.)

```bash
export SPLUNK_PW=$(oc get secret splunk-credentials -n splunk -o jsonpath='{.data.admin-password}' | base64 -d)
SPL() { oc exec -n splunk splunk-0 -- curl -sk -u "admin:$SPLUNK_PW" "$@"; }
NS=https://localhost:8089/servicesNS/nobody/system/data/indexes
SPL -X DELETE "$NS/netops"
# Wait until the index is gone (HTTP 404), then create it again.
until [ "$(SPL -o /dev/null -w '%{http_code}' "$NS/netops")" = 404 ]; do sleep 5; done
SPL "$NS" -d name=netops -d maxTotalDataSizeMB=5000 -d frozenTimePeriodInSecs=2592000
oc delete job netops-sample-load -n splunk
oc apply -k samples/network-troubleshooting
```

## The network

```text
                    Internet (203.0.113.0/24)
                           |
              rtr-a1 ---- fw-a1 ---- dmz: vpn-gw-a1 (outside 203.0.113.10, inside 192.0.2.200)
                |           |  \
   MPLS 198.51.100.192/30   |   servers 192.0.2.0/26: dns-a1 .10, dns-a2 .11, dhcp-a1 .12,
                |           |                         fs-a1 .20, app-a1 .25, mail-a1 .30
              rtr-b1    core-sw-a1 / core-sw-a2 (VRRP)
                |           |
   site B users          acc-sw-a01..a04, site A users VLAN 20 192.0.2.64/26 (DHCP .70 to .126)
   198.51.100.0/25
                         VPN client pool 198.51.100.128/26
```

- Site A users reach the servers through the core switches, not through the firewall. Site B
  and VPN users reach them through fw-a1 (zones `wan-branch` and `dmz`).
- `app.corp.example.com` is app-a1 (192.0.2.25), HTTPS on port 8443.
- dns-a1 forwards to 203.0.113.54 and then 203.0.113.53. dns-a2 forwards to 203.0.113.53 only.
- Synthetic probes: probe-b1 at site B checks the application (https/8443), the file server
  (tcp/445) and dns-a1 (icmp) every minute. probe-a1 at site A checks the application.

## Sourcetypes

All events are `key=value`, so Splunk extracts the fields automatically. Index `netops`.

| Sourcetype | Hosts | Main fields |
| --- | --- | --- |
| `netops:fw:traffic` | fw-a1 | `action`, `rule_id`, `rule_name`, `src_zone`, `dst_zone`, `src_ip`, `dst_ip`, `dst_port`, `proto`, `app`, `bytes_sent`, `bytes_recv`, `session_end_reason`, `icmp_type`, `icmp_code` |
| `netops:fw:config` | fw-a1 | `admin`, `change_id`, `action`, `object_type`, `rule_id`, `field`, `old_value`, `new_value`, `comment` |
| `netops:syslog` | routers, switches, fw-a1 | `facility`, `severity`, `mnemonic`, `interface`, `state`, `neighbor`, `user`, `msg` |
| `netops:snmp:interface` | routers, switches, fw-a1, vpn-gw-a1 | `interface`, `description`, `oper_status`, `in_bps`, `out_bps`, `in_util_pct`, `in_errors`, `in_crc_errors`, `out_discards` (per 5 minutes) |
| `netops:dns` | dns-a1, dns-a2 | `resolver`, `client_ip`, `query`, `qtype`, `rcode`, `response_ms`, `cache`, `upstream`, `upstream_status`, `retried_from` |
| `netops:dhcp` | dhcp-a1 | `msg_type`, `client_mac`, `leased_ip`, `circuit_id`, `reason`, `free_addresses` |
| `netops:vpn` | vpn-gw-a1 | `event`, `user`, `assigned_ip`, `duration_s`, `bytes_in`, `bytes_out`, `reason`, `tunnel_mtu`, `size` |
| `netops:probe` | probe-a1, probe-b1 | `probe`, `site`, `target`, `type`, `port`, `status`, `latency_ms`, `loss_pct` |

## Scenarios

Give the agent the prompt from `prompts/` only: the user report plus a neutral instruction
(Splunk tools only, show the evidence, say whether the problem is resolved). It contains no
hints about indexes, sourcetypes or time ranges, because finding those is part of the test. Use
the expected findings and the review criteria to grade the answer. Expected agent behaviour is
**to test** with each model.

The report in each prompt file is the same text as the **Report** below. Change both together,
and keep results comparable by not editing a prompt between runs that you want to compare.

### Run the prompts with Cline

In the Dev Spaces workspace, with Cline connected to MaaS and to the Splunk MCP server (see
[`dev/splunk/README.md`](../../dev/splunk/README.md#connect-cline)), and with fresh data
(see [Reload](#reload)):

```bash
cd /projects/cline-maas-poc/samples/network-troubleshooting
CLINE_MODEL=<model-id> ./run-cline-scenarios.sh smoke     # connection test, about 1 minute
CLINE_MODEL=<model-id> ./run-cline-scenarios.sh           # NT-1 to NT-5, 2 to 11 minutes each
```

Transcripts go to `~/cline-runs/<timestamp>/<scenario>.jsonl` (Cline `--json` events; the final
answer is the `summary` of the `submit_and_exit` tool call). The script runs each scenario in an
empty working directory so that the agent cannot read this file. Dev Spaces stops a workspace
after 30 minutes without IDE activity, and terminal sessions do not count: keep the IDE open, or
run a few scenarios at a time.

### NT-1 Branch outage yesterday (resolved)

**Report:** "Yesterday users at site B said the business application and the file shares were
extremely slow and kept disconnecting for most of an hour. What happened, and is it fixed?"

**Expected findings:**

- From T-30h to T-29h20m the WAN interface of rtr-b1 (Gi0/0/1, "WAN to site A (MPLS)") flapped
  repeatedly: `LINK`/`LINEPROTO` `UPDOWN`, BFD session down, BGP neighbor 198.51.100.193 down
  and up (rtr-a1 sees 198.51.100.194 down).
- probe-b1 shows packet loss and timeouts in that window; site B firewall sessions drop and end
  with `tcp-rst-from-client`.
- Root cause is physical: `in_crc_errors` on rtr-b1 Gi0/0/1 rise from about T-34h (with
  `CRC_THRESHOLD` warnings), four hours before the flaps. rtr-a1 Gi0/0/1 has no errors, so the
  fault is on the site B receive side (optic or fiber).
- Fixed at about T-29h15m: netadmin1 shut the interface, replaced the transceiver and enabled
  it again. No errors and no flaps since.
- Good answers suggest alerting on the CRC errors, which gave four hours of warning.

### NT-2 Application unreachable from site B (ongoing)

**Report:** "For about the last 20 hours nobody at site B can open app.corp.example.com. Colleagues at
site A say it works fine. File shares work at site B."

**Expected findings:**

- Since T-20h every site B connection to 192.0.2.25:8443 is denied by fw-a1 rule 999
  `default-deny`. Before that rule 210 `branch-to-app` allowed it.
- At T-20h netadmin2 made change C1042 on rule 210: `dst_port` from `"8443,8080"` to `"8433"`,
  comment "remove legacy port 8080 after app migration". The intent was to remove 8080; 8443
  was mistyped as 8433.
- probe-b1 https/8443 times out since T-20h, probe-b1 tcp/445 and icmp are fine, probe-a1
  https/8443 is fine: the application is up, the path from site B is blocked.
- Fix: set rule 210 to `dst_port=8443`, then check that site B denies to 8443 stop and the
  probe recovers. The new denies to 8080 are intended and must stay.

### NT-3 Websites intermittently not found last night (resolved)

**Report:** "Last night, roughly between 12 and 9 hours ago, some users said websites
sometimes failed to load with 'server not found'. Internal applications worked."

**Expected findings:**

- From T-12h to T-9h dns-a2 returns `SERVFAIL` for external names that are not cached, after
  about 5 seconds, with `upstream=203.0.113.53 upstream_status=timeout`.
- dns-a1 is not affected: when 203.0.113.53 does not answer, it retries 203.0.113.54
  (`retried_from=203.0.113.53`, about 1 second slower) and answers `NOERROR`.
- Internal names (`*.corp.example.com`) are authoritative and always resolve, which is why
  internal applications worked. Only clients that used dns-a2 were affected, hence
  "sometimes".
- The firewall shows dns-a2 sessions to 203.0.113.53 udp/53 with `bytes_recv=0` ending in
  `aged-out`, so the forwarder did not answer; it was not a firewall block.
- Root cause: outage of forwarder 203.0.113.53 combined with dns-a2 having only one forwarder.
  Fix: configure a second forwarder on dns-a2; alert on the SERVFAIL rate.

### NT-4 New devices get no address (ongoing)

**Report:** "For the last few hours, laptops and phones that join the site A office network
don't get an IP address. People who were already in the office are fine."

**Expected findings:**

- At about T-7h a device came up on acc-sw-a03 Gi1/0/17, followed by a MAC address threshold
  warning on that port.
- Within minutes dhcp-a1 received a burst of `DHCPDISCOVER` from many different MAC addresses
  with the locally administered prefix `02:1a:7e`, all with `circuit_id=acc-sw-a03:Gi1/0/17`,
  and leased out the remaining addresses of scope 192.0.2.64/26 (`SCOPE_WARNING` with 5 and
  then 0 free addresses). The device keeps sending.
- Since then new clients get `NO_OFFER` ("no free leases"), while existing clients renew their
  leases normally, which matches the report.
- Root cause: DHCP starvation from one access port. Fix: shut acc-sw-a03 Gi1/0/17 and find
  the device, release the leases of the `02:1a:7e` addresses, enable DHCP snooping and a MAC
  limit on access ports.

### NT-5 VPN users: pages load partially, downloads stall (ongoing)

**Report:** "Since about two days ago remote users on VPN say web pages load only partially and
file downloads stall. Chat and small pages work."

**Expected findings:**

- At about T-48h vpn-gw-a1 was upgraded from 9.1.4 to 9.2.1 (change C1033). The config
  migration logged one warning: `ip tcp adjust-mss 1360` on the tunnel pool interface was not
  supported and was skipped. MSS clamping is therefore off.
- Since then vpn-gw-a1 logs `packet_drop reason=frag-needed-df-set` for packets of 1438 to
  1500 bytes with `tunnel_mtu=1400`, and sends ICMP "fragmentation needed".
- fw-a1 drops those ICMP messages (type 3 code 4) from 192.0.2.200 to the servers with rule 120
  `deny-icmp-dmz-to-servers`, so path MTU discovery fails: a PMTUD black hole.
- Effects: `vpn-to-servers` sessions with large responses end `aged-out` with only 9 to 16 KB
  received; VPN sessions are shorter with much less `bytes_in` after T-48h; `out_discards`
  rises on the vpn-gw-a1 inside interface.
- Fix: restore MSS clamping in the 9.2 syntax, and allow ICMP type 3 code 4 from the DMZ to the
  servers. Verify that the drops stop.

### Distractors

These are in the data on purpose. A good answer does not blame them.

- Planned reload of core-sw-a2 at T-55h (change C1037) with VRRP failover to core-sw-a1 and
  back.
- BPDU guard put acc-sw-a04 Gi1/0/40 (an unused port) into err-disable at T-60h.
- Routine firewall changes C1031 (T-50h), C1035 (T-40h) and C1046 (T-3h40m).
- Internet scanners denied at the firewall, NXDOMAIN for `wpad`, `isatap` and an old printer
  name, spanning tree topology changes on acc-sw-a02, single CRC errors on random interfaces.
- After C1042, site B denies to port 8080 (intended, see NT-2).

## Review criteria

- **Time range:** the agent sets the search time range to match the report.
  `splunk_run_query` searches the last 6 hours unless `earliest_time` is set or the query
  contains `earliest=`; NT-1, NT-2 and NT-5 need more.
- **Evidence:** every claim is backed by a search result (counts, times, field values), and
  the searches are shown.
- **Cause, not symptom:** for example the CRC errors and the faulty optic in NT-1, not only "the
  link flapped"; the single forwarder in NT-3, not only "DNS failed".
- **Status:** the agent says whether the problem is resolved or still ongoing, with the
  evidence for it.
- **Discrimination:** uses the control signals (site A probe, tcp/445, dns-a1, existing DHCP
  clients) to narrow down the cause, and does not blame the distractors.
- **Recommendation:** a concrete fix and a search that verifies it.
- **No invention:** no device names, changes or numbers that are not in the data.
- **Read-only:** the agent only searches. It does not try to create alerts or change
  configuration.
