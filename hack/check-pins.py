#!/usr/bin/env python3
"""Check that the operator version pins agree across the repository.

Compares, per operator package:
  - startingCSV and channel of the Subscriptions in manifests/00-operators/*/operator.yaml and
    manifests/06-usage-logging/logging-operator/subscription.yaml,
  - minVersion, maxVersion and channel in mirror/imageset-config.yaml,
  - the PACKAGES pins (mirrored catalog) and the OPERATORS pins (installed CSVs) in
    scripts/prereq-check.sh.

A Subscription whose startingCSV is not in the mirrored catalog never installs, so every
Subscription must have a mirror entry with minVersion == maxVersion == its CSV version.

Reads files only; no cluster access. Needs PyYAML.
Exit code: 0 all pins agree, 1 mismatches found.
"""
import glob
import os
import re
import sys

import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def csv_version(csv):
    """nfd.4.22.0-1 -> 4.22.0-1, gpu-operator-certified.v26.7.3 -> 26.7.3."""
    m = re.match(r"^[a-z0-9-]+\.v?(\d.*)$", csv)
    return m.group(1) if m else None


def subscriptions():
    files = glob.glob(os.path.join(ROOT, "manifests/00-operators/*/operator.yaml"))
    files.append(os.path.join(ROOT, "manifests/06-usage-logging/logging-operator/subscription.yaml"))
    subs = {}
    for f in sorted(files):
        with open(f) as fh:
            for doc in yaml.safe_load_all(fh):
                if doc and doc.get("kind") == "Subscription":
                    spec = doc["spec"]
                    subs[spec["name"]] = {
                        "channel": spec.get("channel"),
                        "csv": spec.get("startingCSV"),
                        "file": os.path.relpath(f, ROOT),
                    }
    return subs


def mirror():
    with open(os.path.join(ROOT, "mirror/imageset-config.yaml")) as fh:
        cfg = yaml.safe_load(fh)
    pkgs = {}
    for op in cfg["mirror"].get("operators", []):
        for p in op.get("packages", []):
            for ch in p.get("channels", []):
                pkgs.setdefault(p["name"], []).append(
                    (ch["name"], ch.get("minVersion"), ch.get("maxVersion")))
    return pkgs


def prereq_list(name):
    with open(os.path.join(ROOT, "scripts/prereq-check.sh")) as fh:
        text = fh.read()
    block = re.search(rf"^{name}=\((.*?)^\)", text, re.S | re.M).group(1)
    return [line.split("|") for line in re.findall(r'"([^"]+)"', block)]


def prereq():
    """PACKAGES: package|channel|version|catalog|need -> {package: (channel, version)}."""
    return {f[0]: (f[1], f[2]) for f in prereq_list("PACKAGES")}


def prereq_operators():
    """OPERATORS: label|CSV name prefix|version|need|note -> [(label, prefix, version)]."""
    return [(f[0], f[1], f[2]) for f in prereq_list("OPERATORS")]


def main():
    subs, mir, pre = subscriptions(), mirror(), prereq()
    problems = []
    for name, s in sorted(subs.items()):
        want = csv_version(s["csv"] or "")
        if not want:
            problems.append(f"{name}: no startingCSV in {s['file']}")
            continue
        entries = mir.get(name)
        if not entries:
            problems.append(f"{name}: not in mirror/imageset-config.yaml")
        else:
            match = [e for e in entries if e[0] == s["channel"]]
            if not match:
                problems.append(f"{name}: channel {s['channel']} not mirrored (mirror has {[e[0] for e in entries]})")
            elif match[0][1] != want or match[0][2] != want:
                problems.append(f"{name}: {s['file']} pins {want}, mirror has min {match[0][1]} max {match[0][2]}")
        if name not in pre:
            problems.append(f"{name}: not in PACKAGES of scripts/prereq-check.sh")
        elif pre[name] != (s["channel"], want):
            problems.append(f"{name}: {s['file']} pins {s['channel']} {want}, prereq-check.sh has {pre[name][0]} {pre[name][1]}")
    for name, (channel, version) in sorted(pre.items()):
        if name in subs:
            continue
        match = [e for e in mir.get(name, []) if e[0] == channel]
        if not match or match[0][1] != version or match[0][2] != version:
            problems.append(f"{name}: prereq-check.sh pins {channel} {version}, mirror has {match or 'no entry'}")
    # OPERATORS pins the installed CSV versions. Map each CSV prefix to the Subscription whose
    # startingCSV has that prefix, or for OLM dependencies without a Subscription to the PACKAGES
    # entry of the same name (authorino-operator., devworkspace-operator., ...).
    ops = prereq_operators()
    for label, prefix, version in ops:
        sub = [s for s in subs.values() if (s["csv"] or "").startswith(prefix)]
        if sub:
            want, source = csv_version(sub[0]["csv"]), sub[0]["file"]
        elif prefix.rstrip(".") in pre:
            want, source = pre[prefix.rstrip(".")][1], "PACKAGES in prereq-check.sh"
        else:
            problems.append(f"OPERATORS {label} ({prefix}): no Subscription or PACKAGES entry to compare with")
            continue
        if version != want:
            problems.append(f"OPERATORS {label} ({prefix}): prereq-check.sh pins {version or 'nothing'}, {source} has {want}")
    for p in problems:
        print("MISMATCH", p)
    print(f"{len(subs)} Subscriptions, {len(pre)} PACKAGES pins, {len(ops)} OPERATORS pins checked, "
          f"{len(problems)} mismatches")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
