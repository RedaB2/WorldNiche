#!/usr/bin/env python3
"""Validate this run's completed jobs and exact test evidence, including intentional skips."""
import json
import os
import re

from scripts.ci_shards import ui_shards


def validate(needs, draft):
    if draft not in ("true", "false"):
        raise ValueError("Missing or invalid pull request draft status.")
    if not isinstance(needs, dict) or set(needs) != {"secrets", "web", "backend", "swift", "native", "ui"}:
        raise ValueError("The gate did not receive the expected six job results.")
    plan = json.loads(needs["secrets"]["outputs"]["plan"])
    if (not isinstance(plan, dict) or set(plan) != {"swift", "build", "ui", "deny", "diagnostic"}
            or not isinstance(plan["build"], bool) or not isinstance(plan["diagnostic"], bool)):
        raise ValueError("Invalid check plan. Inspect the routing step.")
    for key in ("swift", "ui", "deny"):
        ids = plan[key]
        pattern = r"[a-z][a-z0-9_]*" if key == "swift" else r"\w+/test\w+"
        if (not isinstance(ids, list) or not all(isinstance(i, str) and re.fullmatch(pattern, i) for i in ids)
                or len(ids) != len(set(ids))):
            raise ValueError(f"Invalid or duplicate {key} identifiers in the plan.")
    permission = [test for test in plan["ui"] if test.endswith("/testFirstLaunchQuizReminderPermission")]
    if (plan["ui"] and not plan["build"]) or len(permission) > 1 or plan["deny"] != permission:
        raise ValueError("The simulator selection is inconsistent with the build or permission plan.")

    expected = {"secrets": True, "web": True, "backend": True,
                "swift": bool(plan["swift"]), "native": plan["build"], "ui": bool(plan["ui"])}
    for job, required in expected.items():
        result = "success" if required else "skipped"
        if needs[job]["result"] != result:
            raise ValueError(f"Expected {job} to report {result}. Inspect the job and selection summary.")

    swift = needs["swift"].get("outputs", {}).get("verified", "")
    native = needs["native"].get("outputs", {})
    if native.get("built", "") != ("true" if plan["build"] else ""):
        raise ValueError("Missing or unexpected iOS build confirmation.")
    if (not plan["swift"] and swift != "") or native.get("verified", ""):
        raise ValueError("Received unexpected test evidence.")

    # Each matrix child owns one output. Verify its exact assignment, then
    # independently compare the combined evidence against the original plan.
    outputs = needs["ui"].get("outputs", {})
    shards = ui_shards(plan)
    if set(outputs) != {f"shard_{part['number']}" for part in shards}:
        raise ValueError("Missing or unexpected UI shard evidence.")
    ui = {"ui": [], "deny": []}
    for part in shards:
        actual = json.loads(outputs[f"shard_{part['number']}"])
        if actual != {key: part[key] for key in ui}:
            raise ValueError(f"Incorrect UI evidence from shard {part['number']}.")
        for key in ui:
            ui[key].extend(actual[key])
    for key, actual in {"swift": json.loads(swift) if plan["swift"] else [], **ui}.items():
        if not isinstance(actual, list) or sorted(actual) != sorted(plan[key]):
            raise ValueError(f"The verified {key} identifiers differ from the selected tests.")

    if plan["diagnostic"]:
        if draft != "true":
            raise ValueError("Focused draft diagnostics cannot satisfy required checks.")
        return ("::warning::Focused draft checks passed. Cumulative validation is still outstanding. "
                "No merge gate was issued. Mark this PR ready for review to run required checks.")
    return (f"Verified all selected checks. Swift suites {len(plan['swift'])}, "
            f"iOS build {'passed' if plan['build'] else 'not selected'}, "
            f"UI tests {len(plan['ui'])}, additional Deny tests {len(plan['deny'])}.")


if __name__ == "__main__":
    try:
        message = validate(json.loads(os.environ["CI_NEEDS"]), os.environ["CI_DRAFT"])
        failed = False
    except (KeyError, TypeError, AttributeError, json.JSONDecodeError):
        message = "Missing or malformed CI results. Check the plan and job outputs."
        failed = True
    except ValueError as error:
        message = str(error)
        failed = True
    print(("::error::" if failed else "") + message)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            print(message.removeprefix("::warning::"), file=summary)
    raise SystemExit(int(failed))
