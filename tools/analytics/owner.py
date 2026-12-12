#!/usr/bin/env python3
"""Private, on-demand PostHog viewer. No public listener, files of event data or client keys."""
import argparse
import datetime as dt
import getpass
import http.client
import http.server
import json
from pathlib import Path
import re
import secrets
import sys
import tempfile
import threading
import time
import uuid
import webbrowser

ROOT = Path(__file__).resolve().parent
FILES = {"/": "index.html", **{"/" + name: name for name in (
    "dashboard.css", "dashboard.js", "metrics.mjs", "fixture.mjs", "auth.mjs")}}
SCHEMA = json.loads((ROOT / "schema.json").read_text())
NAME = "worldniche_ios_v1"
PAGE_SIZE = 10000
MAX_EVENTS = 250000
# No client-controlled SQL, property bags, person joins, exceptions or arbitrary text.
SQL = """SELECT toString(uuid), toUnixTimestamp64Milli(timestamp), properties.wn_actor,
    properties.wn_session, properties.wn_audience, event, properties.wn_version,
    properties.wn_build, properties.wn_os, properties.wn_device, properties.wn_operation,
    properties.wn_kind, properties.wn_group
FROM events
WHERE timestamp >= now() - INTERVAL 90 DAY AND timestamp <= now()
    AND properties.wn_schema = '1' AND properties.wn_environment = 'production'
    AND (startsWith(event, 'wn_') OR event = '$exception')
ORDER BY timestamp ASC, toInt(properties.wn_order) ASC, uuid ASC"""
QUERY = {"kind": "HogQLQuery", "query": SQL}


class Denied(Exception):
    pass


class Capacity(Exception):
    pass


def normalize(row, ids):
    """Re-key UUIDs per refresh. Browser receives only a reviewed, finite vocabulary."""
    event_id, timestamp, actor, session, audience, event, version, build, os, device, operation, kind, group = row
    if audience not in ("guest", "account") or device not in ("phone", "tablet", "duo"):
        raise ValueError()
    if not all(re.fullmatch(r"[0-9]{1,10}(\.[0-9]{1,5}){0,3}", value) for value in (version, build, os)):
        raise ValueError()
    name = event.removeprefix("wn_")
    active = False
    if event == "$exception":
        if operation != "runtime" or kind not in SCHEMA["crashes"]:
            raise ValueError()
        name = "crash"
        operation = "native"
        if group:
            if not re.fullmatch(r"0x[0-9a-f]{1,16}", group):
                raise ValueError()
            operation += "_" + group
    elif event == "wn_failure":
        if operation not in SCHEMA["operations"] or kind not in SCHEMA["failures"]:
            raise ValueError()
    elif event == "wn_session_started" or (event.startswith("wn_") and name in SCHEMA["events"]):
        active = SCHEMA["events"].get(name, False)
        operation = kind = ""
    else:
        raise ValueError()

    def alias(value):
        return ids.setdefault(uuid.UUID(value), str(len(ids) + 1))

    date = dt.datetime.fromtimestamp(int(timestamp) / 1000, dt.timezone.utc)
    return dict(id=alias(event_id), at=date.isoformat(timespec="milliseconds"), actor=alias(actor),
                session=alias(session), audience=audience, event=name, active=active, version=version,
                build=build, os=os, device=device, operation=operation, kind=kind)


class PostHog:
    def __init__(self, region, organization, project, key):
        if region not in ("us", "eu") or not re.fullmatch(r"phx_[a-zA-Z0-9_-]{20,160}", key):
            raise Denied()
        self.host = region + ".posthog.com"
        self.org = str(uuid.UUID(organization))
        self.project = int(project)
        self.key = key
        self.endpoints = f"/api/projects/{self.project}/endpoints/"

    def request(self, path, body=None, allow_missing=False):
        # HTTPSConnection never follows redirects. Never log a response body or request headers.
        connection = http.client.HTTPSConnection(self.host, timeout=35)
        try:
            connection.request("GET" if body is None else "POST", path,
                               None if body is None else json.dumps(body),
                               {"Authorization": "Bearer " + self.key, "Content-Type": "application/json"})
            response = connection.getresponse()
            if not (200 <= response.status < 300):
                if allow_missing and response.status == 404:
                    return None
                if response.status in (401, 403):
                    raise Denied()
                raise ValueError()
            return json.loads(response.read(16 * 1024 * 1024))
        finally:
            connection.close()

    def authorize(self):
        # A dedicated organization with one human owner. Do not infer access from the iOS account.
        base = f"/api/organizations/{self.org}/"
        me = self.request("/api/users/@me/")
        members = self.request(base + "members/?limit=2")
        project = self.request(base + f"projects/{self.project}/")
        for resource in ("service_accounts", "invites"):
            listing = self.request(base + resource + "/?limit=1")
            if listing.get("count") != 0 or listing.get("next") or listing.get("results") != []:
                raise Denied()
        rows = members.get("results", [])
        if (members.get("count") != 1 or members.get("next") or len(rows) != 1
                or rows[0].get("level") != 15 or not me.get("uuid")
                or rows[0].get("user", {}).get("uuid") != me["uuid"]
                or project.get("organization") != self.org or project.get("id") != self.project):
            raise Denied()

    def endpoint(self, create=False):
        self.authorize()
        path = self.endpoints + NAME + "/"
        endpoint = self.request(path, allow_missing=create)
        if endpoint is None and create:
            self.request(self.endpoints, {"name": NAME, "query": QUERY, "is_active": True,
                                         "is_materialized": False, "data_freshness_seconds": 900,
                                         "description": "WorldNiche iOS v1, private owner dashboard"})
            endpoint = self.request(path)
        query = endpoint.get("query") or {}
        if (endpoint.get("name") != NAME or endpoint.get("is_active") is not True
                or query.get("kind") != "HogQLQuery" or query.get("query") != SQL):
            raise Denied()
        return path, endpoint["current_version"]

    def events(self):
        endpoint, version = self.endpoint()
        path = endpoint + "run/"
        rows, ids, seen = [], {}, set()
        offset = 0
        while True:
            # Direct reads require a materialized endpoint. The owner runs this
            # query on demand and needs a fresh snapshot after ingestion.
            page = self.request(path, {"limit": PAGE_SIZE, "offset": offset,
                                       "refresh": "force", "version": version})
            batch = page["results"]
            if not isinstance(batch, list) or page.get("error"):
                raise ValueError()
            if offset + len(batch) > MAX_EVENTS:
                raise Capacity()
            for row in batch:
                item = normalize(row, ids)
                if item["id"] not in seen:
                    rows.append(item)
                    seen.add(item["id"])
            offset += len(batch)
            if not page.get("hasMore", len(batch) == PAGE_SIZE):
                return rows
            if not batch or offset >= MAX_EVENTS:
                raise Capacity()


class Viewer(http.server.ThreadingHTTPServer):
    def __init__(self, source=None, port=0):
        super().__init__(("127.0.0.1", port), Handler)
        self.source = source
        self.origin = f"http://127.0.0.1:{self.server_port}"
        self.lock = threading.Lock()
        self.ticket = secrets.token_urlsafe(32)
        self.session = None
        self.started = time.monotonic()

    def authenticated(self, authorization, exchange=False):
        with self.lock:
            credential = self.ticket if exchange else self.session
            limit = 60 if exchange else 3600
            if (not credential or time.monotonic() - self.started > limit
                    or not secrets.compare_digest(authorization.encode(), ("Bearer " + credential).encode())):
                return False
            if exchange:
                self.ticket = None
                self.session = secrets.token_urlsafe(32)
            return True


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body=None, mime="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", mime + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Content-Security-Policy", "default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Cross-Origin-Resource-Policy", "same-origin")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(data)

    def local(self):
        return ("http://" + self.headers.get("Host", "") == self.server.origin
                and self.headers.get("Origin", self.server.origin) == self.server.origin
                and (self.headers.get("Sec-Fetch-Site") in (None, "same-origin", "none")
                     or (self.command == "GET" and self.path == "/" and "Origin" not in self.headers
                         and self.headers.get("Sec-Fetch-Mode") == "navigate")))

    def do_POST(self):
        if (not self.local() or self.path != "/api/open" or not self.server.source
                or not self.server.authenticated(self.headers.get("Authorization", ""), exchange=True)):
            return self.reply(403)
        self.reply(200, {"token": self.server.session})

    def do_GET(self):
        if not self.local():
            return self.reply(403)
        if self.path == "/favicon.ico":
            return self.reply(204, b"")
        if self.path in FILES:
            path = ROOT / FILES[self.path]
            mime = {".html": "text/html", ".css": "text/css"}.get(path.suffix, "text/javascript")
            return self.reply(200, path.read_bytes(), mime)
        if self.path != "/api/events":
            return self.reply(404)
        if not self.server.source:
            return self.reply(200, dict(mode="synthetic", now="2026-12-11T22:00:00Z", events=[]))
        if not self.server.authenticated(self.headers.get("Authorization", "")):
            return self.reply(403)
        try:
            events = self.server.source.events()
        except Denied:
            return self.reply(403)
        except Capacity:
            return self.reply(413)
        except Exception:
            return self.reply(502)
        self.reply(200, dict(mode="posthog", now=dt.datetime.now(dt.timezone.utc).isoformat(), events=events))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["demo", "provision", "open"])
    parser.add_argument("--region", choices=["us", "eu"])
    parser.add_argument("--organization")
    parser.add_argument("--project", type=int)
    parser.add_argument("--port", type=int, help="Synthetic preview only")
    args = parser.parse_args()
    source = None
    if args.command != "demo":
        if not all([args.region, args.organization, args.project]) or args.port or not sys.stdin.isatty():
            parser.error("Use a terminal and supply --region, --organization and --project.")
        try:
            source = PostHog(args.region, args.organization, args.project, getpass.getpass("PostHog personal API key: "))
            source.endpoint(create=args.command == "provision")
        except Exception:
            sys.exit("Access or endpoint verification failed. Check the sole owner, scopes, region and endpoint definition.")
        if args.command == "provision":
            print("Verified private WorldNiche endpoint.")
            return
    with Viewer(source, args.port or 0) as server:
        if not source:
            print("Synthetic dashboard", server.origin, flush=True)
            server.serve_forever()
            return
        # Use a user-private temporary file so no ticket enters shell history,
        # process arguments, HTTP logs, or the system clipboard.
        with tempfile.TemporaryDirectory() as directory:
            bootstrap = Path(directory) / "launch.html"
            bootstrap.write_text(f'<script>location.replace("{server.origin}/#{server.ticket}")</script>')
            if not webbrowser.open(bootstrap.as_uri()):
                sys.exit("Could not launch the private browser tab.")
            server.timeout = 1
            print("Private dashboard open for one hour. Press Ctrl-C to close the server.")
            while time.monotonic() - server.started <= 3600:
                server.handle_request()
                if server.ticket is None:
                    bootstrap.unlink(missing_ok=True)
                elif time.monotonic() - server.started > 60:
                    sys.exit("The launch ticket expired. Reopen the dashboard.")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
