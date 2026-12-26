#!/usr/bin/env python3
"""Choose development or release checks from the GitHub event and local Git history."""
import json
import os
from pathlib import Path
import re
import subprocess

from scripts.ci_inventory import inventory
from scripts.ci_plan import APP, ROOT, all_native, plan, swift_suites
from scripts.ci_shards import ui_shards


def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root, stderr=subprocess.PIPE).decode()


def commit(root, sha):
    if not isinstance(sha, str) or not re.fullmatch("[0-9a-f]{40}", sha) or sha == "0" * 40:
        raise ValueError("Missing commit")
    if git(root, "cat-file", "-t", sha).strip() != "commit":
        raise ValueError("Expected commit")
    return sha


def merge_base(root, base, head):
    # Criss-cross histories do not have a unique comparison.
    return commit(root, git(root, "merge-base", "--all", base, head).strip())


def changes(root, base, head):
    # No rename detection: always see both a removed dependency and its destination.
    fields = git(root, "diff", "--name-status", "--no-renames", "-z", base, head, "--").split("\0")
    if fields.pop() or len(fields) % 2:
        raise ValueError("Malformed Git diff")
    result = []
    for status, path in zip(fields[::2], fields[1::2]):
        lines = ""
        if path.startswith(APP) and path.endswith(".swift") and status in ("M", "A"):
            diff = git(root, "diff", "--no-ext-diff", "--no-textconv", "-U0", base, head, "--", path)
            lines = "\n".join(line[1:] for line in diff.splitlines() if line.startswith(("+", "-")))
            if not lines:
                raise ValueError("Unrecognized Swift diff")
        result.append((status, path, lines))
    return result


def metadata_only(event, payload):
    changed = payload.get("changes")
    return (event == "pull_request" and payload.get("action") == "edited"
            and isinstance(changed, dict) and bool(changed) and changed.keys() <= {"title", "body"})


def comparisons(root, event, payload):
    """Return cumulative changes, optional verified draft delta, and the comparison type."""
    if event == "push":
        base, head = (commit(root, payload[k]) for k in ("before", "after"))
        if payload.get("forced") or merge_base(root, base, head) != base:
            raise ValueError("Rewritten history")
        return changes(root, base, head), None, "All commits pushed to main"
    if event == "merge_group":
        return [], None, "Merge queue"

    pr = payload["pull_request"]
    base = commit(root, pr["base"]["sha"])
    head = commit(root, pr["head"]["sha"])
    fork = merge_base(root, base, head)
    cumulative = changes(root, fork, head)
    scope = "Cumulative PR"
    if pr["base"]["ref"] != "main":
        # Cover the stack itself, including any updates on the parent after the fork.
        main = commit(root, git(root, "rev-parse", "refs/remotes/origin/main").strip())
        cumulative.extend(changes(root, merge_base(root, main, base), base))
        scope = "Cumulative PR and parent stack"
    if not cumulative or payload["action"] != "synchronize":
        return cumulative, None, scope
    before = commit(root, payload["before"])
    if (payload.get("after") != head or payload.get("forced") or before == head
            or merge_base(root, before, head) != before or merge_base(root, fork, before) != fork):
        raise ValueError("Unverified update")
    if pr["draft"] is not True or git(root, "rev-list", "--merges", f"{before}..{head}"):
        return cumulative, None, scope
    return cumulative, changes(root, before, head), scope


def full_run(event, payload):
    if event != "pull_request":
        # Manual dispatch and unknown triggers always get the full suite.
        return event not in ("push", "merge_group")
    try:
        pr = payload["pull_request"]
        ref, draft = pr["head"]["ref"], pr["draft"]
    except (KeyError, TypeError):
        return True
    if not isinstance(ref, str) or not ref or not isinstance(draft, bool):
        return True
    # Internal TestFlight builds use names such as release/2.0-internal-21.
    internal = re.fullmatch(r"release/[0-9]+(?:\.[0-9]+)*-internal-[0-9]+", ref)
    return not draft and ref.startswith("release/") and not internal


def route(event, payload, root=ROOT):
    groups, suites = inventory(root), swift_suites(root)
    if metadata_only(event, payload):
        scope = "PR text edit only"
        selected = {"swift": [], "build": False, "ui": [], "deny": [], "diagnostic": False}
        reasons = ["No code changed. The original code checks are still required."]
    elif full_run(event, payload):
        scope = "Full validation"
        selected = all_native(groups, suites, run_ui=True)
        reasons = ["All Swift suites and all hosted UI tests."]
    else:
        try:
            cumulative, delta, scope = comparisons(root, event, payload)
        except (KeyError, TypeError, AttributeError, ValueError, subprocess.CalledProcessError):
            cumulative, delta, scope = [], None, "Unverified diff, base, stack or history"
        required, reasons = plan(cumulative, groups, suites)
        selected = required
        if delta:
            selected, reasons = plan(delta, groups, suites)
            # Only draft updates can narrow the comparison. Ready PRs always use the entire diff.
            selected["diagnostic"] = ((required["build"] and not selected["build"])
                                      or not set(required["swift"]) <= set(selected["swift"]))
            scope = "Draft update across all pushed commits"
        if selected["build"]:
            reasons.append("Hosted UI tests run on release candidates or via Actions → Checks → Run workflow.")
    summary = [f"### {scope}", *[f"- {reason}" for reason in reasons],
               "- Always run secret, private file, website, listing and backend checks.",
               "- Swift suites: " + (", ".join(selected["swift"]) or "none"),
               "- App compilation: " + ("yes" if selected["build"] else "no"),
               f"- UI tests: {len(selected['ui'])}. Additional fresh Deny runs: {len(selected['deny'])}."]
    if selected["diagnostic"]:
        summary.append(f"\n**Cumulative checks outstanding.** Mark ready to run the complete PR selection "
                       f"({len(required['swift'])} Swift suites, build {required['build']}). "
                       "Previous failures and cancellations remain unresolved.")
    if selected["ui"]:
        summary.extend(["", "Selected UI tests", *[f"- `{test}`" for test in selected["ui"]]])
    return selected, "\n".join(summary)


if __name__ == "__main__":
    event = os.environ["GITHUB_EVENT_NAME"]
    payload = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    result, message = route(event, payload)
    shards = ui_shards(result)
    for shard in shards:
        message += f"\n- UI shard {shard['number']}: {len(shard['ui'])} tests, {len(shard['deny'])} fresh Deny runs."
    print(message)
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("matrix=" + json.dumps({"include": shards}, separators=(",", ":")), file=output)
        print("plan=" + json.dumps(result, separators=(",", ":")), file=output)
        print(f"metadata={str(metadata_only(event, payload)).lower()}", file=output)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        print(message, file=summary)
