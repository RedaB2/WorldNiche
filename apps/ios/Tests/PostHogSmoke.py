"""Exercise offline persistence, a real Swift trap and sanitized next-launch delivery."""
import gzip
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import subprocess
import sys
from threading import Thread


class Listener(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        self.server.unexpected.append("GET")
        self.send_error(403)

    def do_POST(self):
        if self.path.rstrip("?") != "/i/v1/analytics/events":
            self.server.unexpected.append("POST")
            self.send_error(403)
            return
        raw = self.rfile.read(int(self.headers["Content-Length"]))
        if self.headers.get("Content-Encoding") == "gzip":
            raw = gzip.decompress(raw)
        self.server.events.extend(json.loads(raw)["batch"])
        self.send_response(503 if self.server.mode == "crash" else 200)
        self.end_headers()
        self.wfile.write(b'{"results":{}}')
        expected = 4 if self.server.mode == "crash" else 5
        if len(self.server.events) >= expected:
            self.server.receipt.touch()


def smoke(probe, device, bundle, server):
    home = Path(subprocess.check_output(
        ["xcrun", "simctl", "get_app_container", device, bundle, "data"], text=True
    ).strip())
    binary = probe / "WorldNiche.app/WorldNiche"
    dsym = probe / "WorldNiche.dSYM"
    symbols = dsym / "Contents/Resources/DWARF/WorldNiche"
    server.unexpected = []
    Thread(target=server.serve_forever, daemon=True).start()

    def run(mode):
        server.mode = mode
        server.events = []
        server.receipt = home / "tmp" / mode
        subprocess.run(
            ["xcrun", "simctl", "launch", "--console", device, bundle, mode, str(server.server_port)],
            capture_output=True, timeout=60, check=True
        )
        assert not server.unexpected
        wire = json.dumps(server.events)
        for disallowed in ("synthetic-private", "unexpected", "$device_id", "$set", "$ip",
                           "/Users/", "crash_info_message", "exception_steps", "$timezone", "$locale"):
            assert disallowed not in wire, disallowed
        for event in server.events:
            props = event["properties"]
            assert event["distinct_id"] == props["wn_actor"]
            assert event["session_id"] == props["wn_session"]
            assert event["options"] == {"process_person_profile": False}
            assert props["$geoip_disable"] is True
        return server.events

    failed = run("crash")
    assert len(list(home.rglob("live_report.plcrash"))) == 1
    assert [e["event"] for e in failed] == [
        "wn_session_started", "wn_journal_opened", "wn_failure", "wn_quiz_requested"
    ]
    assert [e["properties"]["wn_order"] for e in failed] == [1, 2, 3, 1]
    assert [e["properties"]["wn_active"] for e in failed] == [False, True, False, True]
    assert failed[0]["distinct_id"] != failed[-1]["distinct_id"]
    assert failed[0]["session_id"] != failed[-1]["session_id"]

    delivered = run("recover")
    assert not list(home.rglob("live_report.plcrash"))
    assert [e for e in delivered if e["event"] != "$exception"] == failed
    crash, = [e for e in delivered if e["event"] == "$exception"]
    assert crash["distinct_id"] == failed[-1]["distinct_id"]
    assert crash["session_id"] == failed[-1]["session_id"]
    props = crash["properties"]
    assert props["wn_build"] == "43" and props["wn_active"] is False
    assert props["wn_kind"] in {"SwiftTrap", "SIGTRAP", "SIGILL"}
    assert "wn_order" not in props and props["$exception_level"] == "fatal"
    image, = [i for i in props["$debug_images"] if i["code_file"] == "WorldNiche"]
    match = subprocess.check_output(["xcrun", "dwarfdump", "--uuid", dsym, binary], text=True)
    assert match.count(image["debug_id"]) == 2
    frames = props["$exception_list"][0]["stacktrace"]["frames"]
    frame = [f for f in frames if f["in_app"]][-1]
    assert int(props["wn_group"], 16) == int(frame["instruction_addr"], 16) - int(image["image_addr"], 16)
    name = subprocess.check_output(["xcrun", "atos", "-o", symbols, "-l", image["image_addr"],
                                    frame["instruction_addr"]], text=True)
    assert "syntheticTrap" in name
    assert run("revoke") == []
    assert not list(home.rglob("worldnicheSynthetic"))
    print("PostHog loopback passed. Stable retries, identity rotation, crash redaction, dSYM, atos, opt-out purge.")


if __name__ == "__main__":
    with HTTPServer(("127.0.0.1", 0), Listener) as receiver:
        smoke(Path(sys.argv[1]), sys.argv[2], sys.argv[3], receiver)
