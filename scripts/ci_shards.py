"""Balance hosted UI tests without changing the selection or permission coverage."""
import json
from pathlib import Path
from statistics import median

# GitHub Free and Pro allow five concurrent Macs. The build finishes before these start.
MAX_SHARDS = 5
# Rounded XCTest seconds from run 51699056686. Deny includes a second boot and test session.
DENY_SECONDS = 429


def ui_shards(plan):
    if not plan["ui"]:
        return []
    times = json.loads(Path(__file__).with_name("ci_ui_seconds.json").read_text())
    fallback = median(times.values())
    weights = {test: times.get(test, fallback) + (DENY_SECONDS if test in plan["deny"] else 0)
               for test in plan["ui"]}
    shards = [{"number": i + 1, "ui": [], "deny": []} for i in range(min(MAX_SHARDS, len(weights)))]
    loads = [0] * len(shards)
    for test in sorted(weights, key=lambda name: (-weights[name], name)):
        index = min(range(len(shards)), key=loads.__getitem__)
        shards[index]["ui"].append(test)
        if test in plan["deny"]:
            shards[index]["deny"].append(test)
        loads[index] += weights[test]
    for shard in shards:
        shard["ui"].sort()
    return shards
