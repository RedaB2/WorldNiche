#!/usr/bin/env python3
"""Run built UI tests on a ready simulator; retry only the observed XCTest startup stall."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from time import monotonic

OUTPUT = Path("outputs/ci/simulator")
PRODUCTS = Path("outputs/ci/Products")
RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-27-2"
RUNTIME_BUILD = "24B8117"
DEVICE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max"
# On a cold hosted Mac, a simctl client took 160s just to connect after boot.
SIMULATOR_SETUP_TIMEOUT = 300
PASSED = re.compile(r"^Test Case '-\[WorldNicheUITests\.(\w+) (\w+)\]' passed \((\d+(?:\.\d+)?) seconds\)\.$", re.M)


def selection():
    ui = json.loads(os.environ.get("CI_UI", ""))
    deny = json.loads(os.environ.get("CI_DENY", ""))
    if (not isinstance(ui, list) or not ui or any(not isinstance(test, str) or
            not re.fullmatch(r"[A-Za-z_]\w*/test\w+", test) for test in ui) or len(set(ui)) != len(ui)):
        raise ValueError("CI_UI must list unique Class/testMethod identifiers.")
    permission = [test for test in ui if test.endswith("/testFirstLaunchQuizReminderPermission")]
    if len(permission) > 1 or deny != permission:
        raise ValueError("CI_DENY must select only the first-launch permission test from CI_UI.")
    return {"ui": ui, "deny": deny}


def classify(code, summary, log, expected):
    passed = [f"{suite}/{method}" for suite, method, _ in PASSED.findall(log)]
    if (code == 0 and summary.get("result") == "Passed" and expected and sorted(passed) == sorted(expected)
            and summary.get("passedTests") == summary.get("totalTestCount") == len(expected)
            and summary.get("failedTests") == 0
            and summary.get("skippedTests") == 0 and not summary.get("testFailures")):
        return "passed"
    failures = summary.get("testFailures", [])
    # A real test starting is an absolute veto, even if XCTest also reports a stall.
    started = re.search(r"Test Case .+ started\.", log)
    if (code != 0 and not started and not passed and summary.get("passedTests") == 0
            and summary.get("skippedTests") == 0 and summary.get("failedTests") == 1
            and summary.get("totalTestCount") == 1 and len(failures) == 1):
        failure = failures[0]
        if (re.fullmatch(r"WorldNiche-Runner \(\d+\) encountered an error", failure.get("testIdentifierString", ""))
                and "operation never finished bootstrapping" in failure.get("failureText", "")
                and "-[XCTWaiter(StallHandling) handleStalledWait:]" in failure.get("failureText", "")):
            return "runner-startup"
    return "test-failure" if failures else "unverified"


def report(message, level=None):
    print(f"::{level}::{message}" if level else message, flush=True)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as summary:
            summary.write(message + "\n\n")


def capture(command, path, timeout, check=True, env=None):
    print("+ " + " ".join(map(str, command)), flush=True)
    try:
        with path.open("w") as log:
            result = subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, timeout=timeout, env=env)
    finally:
        print(path.read_text(errors="replace"), flush=True)
    if check and result.returncode:
        raise RuntimeError(f"Command failed ({result.returncode}); see {path}")
    return result.returncode


def validate_runtime(runtimes):
    runtime = next((item for item in runtimes if item["identifier"] == RUNTIME and item.get("isAvailable")), None)
    if runtime is None or runtime.get("buildversion") != RUNTIME_BUILD:
        raise RuntimeError(f"Required simulator runtime is unavailable: {RUNTIME} ({RUNTIME_BUILD}). Update the reviewed CI pin.")
    if not any(device["identifier"] == DEVICE for device in runtime.get("supportedDeviceTypes", [])):
        raise RuntimeError(f"The pinned runtime {RUNTIME} does not support {DEVICE}.")


def check_environment():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    capture(["xcodebuild", "-version"], OUTPUT / "xcode.txt", 30)
    capture(["xcrun", "simctl", "list", "runtimes", "--json"], OUTPUT / "runtimes.json", 60)
    runtimes = json.loads((OUTPUT / "runtimes.json").read_text())["runtimes"]
    validate_runtime(runtimes)


def test_minutes(count):
    # Tests average 55 seconds on the hosted Mac, so all 109 need about 100 minutes.
    # Reserve up to 90 seconds per test for larger selections, below the job limit.
    if count <= 38:
        return 45
    return min(150, (3 * count + 1) // 2)


def test_manifest():
    manifests = list(PRODUCTS.glob("*.xctestrun"))
    if len(manifests) != 1 or not manifests[0].is_file():
        raise ValueError("Expected exactly one .xctestrun file from the current build.")
    return manifests[0]


def stop_wallpaper_previews(device_id, directory):
    # On fresh iOS 27.2 phones, rendering the lock screen gallery delayed
    # XCTest's app exit notifications past its 60-second deadline.
    start = monotonic()
    try:
        capture(["xcrun", "simctl", "spawn", device_id, "launchctl", "bootout", "user/501/com.apple.PosterBoard"],
                directory / "posterboard.log", SIMULATOR_SETUP_TIMEOUT)
    except (RuntimeError, subprocess.TimeoutExpired) as error:
        report(f"Could not stop simulator wallpaper previews. Continuing with all tests. {error}", "warning")
    else:
        report(f"Stopped simulator wallpaper previews in {monotonic() - start:.1f}s.")


def run_attempt(number, permission, expected):
    directory = OUTPUT / permission / f"attempt-{number}"
    directory.mkdir(parents=True, exist_ok=False)
    device_id = None
    phase = "simulator setup"
    bundle = directory / "tests.xcresult"
    try:
        manifest = test_manifest()
        start = monotonic()
        capture(["xcrun", "simctl", "create", f"WorldNiche-CI-{permission}-{number}", DEVICE, RUNTIME],
                directory / "device.txt", 60)
        device_id = (directory / "device.txt").read_text().strip()
        # Start the phone and wait for it in one simctl process.
        capture(["xcrun", "simctl", "bootstatus", device_id, "-b"], directory / "bootstatus.log",
                SIMULATOR_SETUP_TIMEOUT)
        stop_wallpaper_previews(device_id, directory)
        phase = "UI test execution"
        ready = monotonic()
        minutes = test_minutes(len(expected))
        code = capture([
            "xcodebuild", "test-without-building",
            "-xctestrun", str(manifest),
            "-destination", f"platform=iOS Simulator,id={device_id}",
            "-parallel-testing-enabled", "NO", "-resultBundlePath", str(bundle),
            *(f"-only-testing:WorldNicheUITests/{test}" for test in expected),
            "CODE_SIGNING_ALLOWED=NO",
        ], directory / "xcodebuild.log", minutes * 60, check=False,
            env={**os.environ, "TEST_RUNNER_WORLDNICHE_REMINDER_PERMISSION": permission})
        finished = monotonic()
        phase = "test result verification"
        capture(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(bundle), "--compact"],
                directory / "summary.json", 300)
        summary = json.loads((directory / "summary.json").read_text())
        log = (directory / "xcodebuild.log").read_text(errors="replace")
        verdict = classify(code, summary, log, expected)
        report(f"{permission} attempt {number} {verdict}. Setup {ready - start:.1f}s, tests {finished - ready:.1f}s. "
               f"{summary.get('passedTests', 0)}/{len(expected)} passed, "
               f"{summary.get('failedTests', 0)} failed, {summary.get('skippedTests', 0)} skipped.")
        times = sorted(((float(t), f"{suite}/{method}") for suite, method, t in PASSED.findall(log)), reverse=True)
        if times:
            report("Slowest passes include " + ", ".join(f"{test} ({t:.1f}s)" for t, test in times[:3]))
        missing = set(expected) - {test for _, test in times}
        if missing and verdict != "runner-startup":
            report("No verified pass for " + ", ".join(sorted(missing)))
        return verdict
    except (OSError, RuntimeError, subprocess.TimeoutExpired, ValueError) as error:
        report(f"Could not complete {phase}: {error}. No automatic retry; inspect simulator-results.", "error")
        return "environment-failure" if phase == "simulator setup" else "unverified"
    finally:
        # Only touch the disposable simulator created by this attempt.
        if device_id:
            for action in ("shutdown", "delete"):
                try:
                    capture(["xcrun", "simctl", action, device_id], directory / f"{action}.log", 60, check=False)
                except (OSError, subprocess.TimeoutExpired) as error:
                    report(f"Simulator cleanup {action} failed: {error}", "warning")


def run_batch(permission, expected, attempt):
    for number in (1, 2):
        verdict = attempt(number, permission, expected)
        if verdict == "passed":
            report(f"All selected {permission} tests passed."
                   + (" Recovered from the known XCTest startup stall on a fresh simulator." if number == 2 else ""))
            return 0
        if verdict == "runner-startup" and number == 1:
            report("XCTest stalled before any test began. Preserving attempt 1 and retrying once on a fresh simulator.", "warning")
            continue
        if verdict == "environment-failure":
            message = "CI environment failed before application tests started; the build could not be validated."
        elif verdict == "runner-startup":
            message = "XCTest startup failed twice; the runner could not validate this build."
        else:
            message = "UI validation failed. Application failures and unknown errors are not retried."
        report(message + " See the simulator-results artifact.", "error")
        return 1


def run_tests(attempt=run_attempt):
    try:
        plan = selection()
    except ValueError as error:
        report(f"Invalid simulator selection. {error}", "error")
        return 1
    for permission, expected in (("allow", plan["ui"]), ("deny", plan["deny"])):
        if expected and run_batch(permission, expected, attempt):
            return 1
    if os.environ.get("GITHUB_OUTPUT"):
        with open(os.environ["GITHUB_OUTPUT"], "a") as output:
            output.write("verified=" + json.dumps(plan, separators=(",", ":")) + "\n")
    return 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--check-environment"]:
        try:
            check_environment()
        except (OSError, RuntimeError, subprocess.TimeoutExpired, ValueError) as error:
            report(f"CI environment setup failed: {error}", "error")
            sys.exit(1)
    elif not sys.argv[1:]:
        sys.exit(run_tests())
    else:
        sys.exit("Usage: python3 scripts/ci_simulator.py [--check-environment]")
