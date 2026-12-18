#!/usr/bin/env python3
"""Print Limitador counters (JSON from GET /counters/{namespace} on stdin) as a table.

Reads stdin only; talks to no cluster. One row per user, subscription, model and window.
"""
import json, sys
rows = []
for c in json.load(sys.stdin):
    v, l = c["set_variables"], c["limit"]
    key = next((x for k, x in v.items() if "selected_subscription_key" in k), "")
    sub = key.split("@")[0].split("/")[-1]
    model = key.split("@")[-1].split("/")[-1]
    user = next((x for k, x in v.items() if "userid" in k), "")
    win = f'{l["seconds"] // 3600}h' if l["seconds"] >= 3600 else f'{l["seconds"] // 60}m'
    used = l["max_value"] - c["remaining"]
    rows.append((sub, user, model, win, used, l["max_value"], f'{100 * used / l["max_value"]:.1f}%', c["expires_in_seconds"]))
print(f'{"SUBSCRIPTION":14} {"USER":12} {"MODEL":22} {"WINDOW":6} {"USED":>10} {"LIMIT":>11} {"USED%":>6} {"RESET_IN_S":>10}')
for r in sorted(rows):
    print(f'{r[0]:14} {r[1]:12} {r[2]:22} {r[3]:6} {r[4]:>10} {r[5]:>11} {r[6]:>6} {r[7]:>10}')
