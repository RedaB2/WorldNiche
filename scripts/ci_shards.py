"""Balance hosted UI tests without changing the selection or permission coverage."""
import json
from pathlib import Path
from statistics import median

# GitHub Free and Pro allow five concurrent Macs. The build finishes before these start.
MAX_SHARDS = 5


def ui_shards(plan):
    # The permission test relaunches the app repeatedly and needs two fresh
    # simulators. Give it a clean XCTest session for each response.
    permission = plan["deny"]
    reserved = [{"number": 1, "ui": permission, "deny": permission}] if permission else []
    regular = [test for test in plan["ui"] if test not in permission]
    if not regular:
        return reserved

    times = json.loads(Path(__file__).with_name("ci_ui_seconds.json").read_text())
    fallback = median(times.values())
    weights = {test: times.get(test, fallback) for test in regular}
    count = min(MAX_SHARDS - len(reserved), len(regular))
    shards = [{"number": len(reserved) + i + 1, "ui": [], "deny": []} for i in range(count)]
    loads = [0] * len(shards)
    for test in sorted(weights, key=lambda name: (-weights[name], name)):
        index = min(range(len(shards)), key=loads.__getitem__)
        shards[index]["ui"].append(test)
        loads[index] += weights[test]
    for shard in shards:
        shard["ui"].sort()
    return reserved + shards
