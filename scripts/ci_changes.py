#!/usr/bin/env python3
"""Choose draft feedback or cumulative validation from the GitHub event and local Git history."""
import json
import os
from pathlib import Path
import re
import subprocess

from scripts.ci_inventory import inventory
from scripts.ci_plan import APP, ROOT, UI, plan, swift_suites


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
    if event != "pull_request":
        return [], None, "Manual, merge queue or unknown event"

    pr = payload["pull_request"]
    base = commit(root, pr["base"]["sha"])
    head = commit(root, pr["head"]["sha"])
    if metadata_only(event, payload):
        return [], None, "PR text edit only"
    if pr["head"]["ref"].startswith("release/"):
        return [], None, "Release validation"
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


# Draft diagnostics only. A shared helper, declaration, ambiguous class or unrecognized
# layout falls back to the file plan. Required checks never rely on method parsing.
METHOD = re.compile(r"^    (?:@MainActor )?func (test\w+)\(\)[^\n]*\{\n.*?^    \}$", re.M | re.S)


def changed_tests(root, path, before, head, groups):
    suite = Path(path).stem
    sources = [git(root, "show", f"{rev}:{path}") for rev in (before, head)]
    if any(re.findall(r"class (\w+): XCTestCase", src) != [suite] for src in sources):
        return set()
    if METHOD.sub(r"\1", sources[0]) != METHOD.sub(r"\1", sources[1]):
        return set()
    old, new = [{m[1]: m[0] for m in METHOD.finditer(src)} for src in sources]
    ids = {f"{suite}/{name}" for name in new if new[name] != old.get(name)}
    hosted = set().union(*(tests for group, tests in groups.items() if group != "local"))
    return ids if ids <= hosted else set()


def route(event, payload, root=ROOT):
    groups, suites = inventory(root), swift_suites(root)
    try:
        cumulative, delta, scope = comparisons(root, event, payload)
    except (KeyError, TypeError, AttributeError, ValueError, subprocess.CalledProcessError):
        cumulative, delta, scope = [], None, "Unverified diff, base, stack or history"
    if scope == "PR text edit only":
        required = {"swift": [], "build": False, "ui": [], "deny": [], "diagnostic": False}
        reasons = ["No code changed. The original code checks are still required."]
    else:
        required, reasons = plan(cumulative, groups, suites, None if cumulative else scope)
    if delta:
        methods = {}
        for status, path, _ in delta:
            if status == "M" and path.startswith(UI) and path.endswith(".swift"):
                methods[path] = changed_tests(root, path, payload["before"], payload["after"], groups)
        selected, feedback = plan(delta, groups, suites, methods=methods)
        # No status or artifact from a prior run is trusted. The final job on a draft
        # always has a different name, even when the two plans happen to coincide.
        selected["diagnostic"] = (required["build"] and not selected["build"]) or any(
            not set(required[key]) <= set(selected[key]) for key in ("swift", "ui", "deny"))
        scope = "Draft update across all pushed commits"
        reasons = feedback
    else:
        selected = required
    summary = [f"### {scope}", *[f"- {reason}" for reason in reasons],
               "- Always run secret, private file, website, listing and backend checks.",
               "- Swift suites: " + (", ".join(selected["swift"]) or "none"),
               "- App compilation: " + ("yes" if selected["build"] else "no"),
               f"- UI tests: {len(selected['ui'])}. Additional fresh Deny runs: {len(selected['deny'])}."]
    if selected["diagnostic"]:
        summary.append(f"\n**Cumulative checks outstanding.** Mark ready to run the complete PR selection "
                       f"({len(required['swift'])} Swift suites, build {required['build']}, "
                       f"{len(required['ui'])} UI cases and {len(required['deny'])} Deny cases). "
                       "Previous failures and cancellations remain unresolved.")
    if selected["ui"]:
        summary.extend(["", "Selected UI tests", *[f"- `{test}`" for test in selected["ui"]]])
    return selected, "\n".join(summary)


if __name__ == "__main__":
    event = os.environ["GITHUB_EVENT_NAME"]
    payload = json.loads(Path(os.environ["GITHUB_EVENT_PATH"]).read_text())
    result, message = route(event, payload)
    print(message)
    with open(os.environ["GITHUB_OUTPUT"], "a") as output:
        print("plan=" + json.dumps(result, separators=(",", ":")), file=output)
        print(f"metadata={str(metadata_only(event, payload)).lower()}", file=output)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
        print(message, file=summary)
