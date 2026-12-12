"""No provider credentials, hosted registrations, or live events."""
import http.client
import json
import threading
import unittest
import uuid
from unittest.mock import patch

import owner


def row(name="wn_quiz_submitted"):
    return [str(uuid.uuid4()), 1797038600888, str(uuid.uuid4()), str(uuid.uuid4()), "guest",
            name, "1.2", "20", "27.2", "duo", None, None, None]


class Provider(owner.PostHog):
    def __init__(self):
        super().__init__("us", str(uuid.uuid4()), 123, "phx_" + "0" * 21)
        self.others = {"service_accounts": [], "invites": []}
        self.posts = []
        self.me = {"uuid": str(uuid.uuid4())}
        self.members = {"count": 1, "results": [{"level": 15, "user": self.me}], "next": None}
        self.metadata = {"organization": self.org, "id": self.project}
        self.definition = None
        self.batches = []

    def request(self, path, body=None, allow_missing=False):
        if path == "/api/users/@me/":
            return self.me
        for resource, users in self.others.items():
            if path == f"/api/organizations/{self.org}/{resource}/?limit=1":
                return {"count": len(users), "results": users, "next": None}
        if path == f"/api/organizations/{self.org}/members/?limit=2":
            return self.members
        if path == f"/api/organizations/{self.org}/projects/123/":
            return self.metadata
        if body is not None:
            self.posts.append((path, body))
        if path == "/api/projects/123/endpoints/":
            self.definition = dict(body, current_version=2)
            return body
        if path == "/api/projects/123/endpoints/worldniche_ios_v1/":
            if self.definition is None and not allow_missing:
                raise owner.Denied()
            return self.definition
        if path == "/api/projects/123/endpoints/worldniche_ios_v1/run/":
            return self.batches.pop(0)
        raise AssertionError(path)


class QueryTests(unittest.TestCase):
    def test_never_accepts_ingest_key_or_arbitrary_destination(self):
        for region, prefix in [("us", "phc_"), ("us.example.com", "phx_")]:
            with self.assertRaises(owner.Denied):
                owner.PostHog(region, str(uuid.uuid4()), 123, prefix + "0" * 21)

    def test_single_owner_and_project_required_before_writes_or_reads(self):
        for change in [lambda p: p.members.update(count=2), lambda p: p.members.update(next="more"),
                       lambda p: p.members["results"][0].update(level=8),
                       lambda p: p.members["results"][0].update(user={"uuid": "other"}),
                       lambda p: p.metadata.update(organization="other"), lambda p: p.metadata.update(id=0),
                       lambda p: p.others.update(service_accounts=[1]), lambda p: p.others.update(invites=[1])]:
            p = Provider()
            change(p)
            with self.assertRaises(owner.Denied):
                p.endpoint(create=True)
            with self.assertRaises(owner.Denied):
                p.events()
            self.assertEqual(p.posts, [])

    def test_provision_once_never_overwrite(self):
        p = Provider()
        p.endpoint(create=True)
        p.endpoint(create=True)
        self.assertEqual(len(p.posts), 1)
        self.assertIs(p.definition["is_materialized"], False)
        self.assertEqual(p.definition["data_freshness_seconds"], 900)
        sql = p.definition["query"]["query"]
        for clause in ("properties.wn_environment = 'production'", "properties.wn_schema = '1'",
                       "INTERVAL 90 DAY", "wn_order", "ORDER BY timestamp", "$exception"):
            self.assertIn(clause, sql)
        self.assertNotIn("properties.*", sql)
        p.definition["query"] = {"query": "SELECT * FROM events", "kind": "HogQLQuery"}
        with self.assertRaises(owner.Denied):
            p.endpoint(create=True)
        self.assertEqual(len(p.posts), 1)

    def test_retries_page_and_diagnostic_projection(self):
        p = Provider()
        p.endpoint(create=True)
        click = row()
        crash = row("$exception")
        crash[2:4] = click[2:4]
        crash[10:] = ["runtime", "SIGTRAP", "0x57be"]
        failure = row("wn_failure")
        failure[10:] = ["music_load", "network", None]
        p.batches = [{"results": [click, click], "hasMore": True}, {"results": [crash, failure], "hasMore": False}]
        events = p.events()
        self.assertEqual([e["event"] for e in events], ["quiz_submitted", "crash", "failure"])
        self.assertEqual([e["active"] for e in events], [True, False, False])
        self.assertEqual(events[1]["operation"], "native_0x57be")
        self.assertEqual(events[0]["actor"], events[1]["actor"])
        self.assertEqual(events[1]["at"], "2026-12-12T01:23:20.888+00:00")
        for value in [click[0], click[2], click[3], p.key]:
            self.assertNotIn(value, json.dumps(events))
        self.assertEqual(p.posts[-1][1]["version"], 2)
        for path, body in p.posts:
            if path.endswith("/run/"):
                self.assertEqual(body["refresh"], "force")
        self.assertEqual([body["offset"] for path, body in p.posts if path.endswith("/run/")], [0, 2])

    def test_no_partial_counts_or_text_injection(self):
        p = Provider()
        p.endpoint(create=True)
        p.batches = [{"results": [row()], "hasMore": True}]
        with patch.object(owner, "MAX_EVENTS", 1), self.assertRaises(owner.Capacity):
            p.events()
        for index in [0, 2, 4, 5, 6, 7, 8, 9]:
            unsafe = row()
            unsafe[index] = "unexpected text"
            with self.assertRaises(ValueError):
                owner.normalize(unsafe, {})
        for name in ["wn_failure", "$exception"]:
            unsafe = row(name)
            unsafe[10:] = ["runtime", "user entered text", None]
            with self.assertRaises(ValueError):
                owner.normalize(unsafe, {})


class AccessTests(unittest.TestCase):
    def setUp(self):
        self.source = Provider()
        self.source.endpoint(create=True)
        self.server = owner.Viewer(self.source)
        thread = threading.Thread(target=self.server.serve_forever, args=(0.02,), daemon=True)
        thread.start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def fetch(self, path="/api/events", token=None, method="GET", **headers):
        connection = http.client.HTTPConnection(*self.server.server_address, timeout=2)
        try:
            if token:
                headers["Authorization"] = "Bearer " + token
            connection.request(method, path, headers=headers)
            response = connection.getresponse()
            self.assertIsNone(response.getheader("Access-Control-Allow-Origin"))
            self.assertEqual(response.getheader("Cache-Control"), "no-store")
            return response.status, response.read()
        finally:
            connection.close()

    def test_no_credentials_client_flags_cors_rebinding_or_source_files(self):
        self.assertEqual(self.server.server_address[0], "127.0.0.1")
        for headers in [{}, {"Host": "example.com"}, {"Origin": "https://example.com"},
                        {"Sec-Fetch-Site": "cross-site"}, {"Cookie": "owner=1"}]:
            self.assertEqual(self.fetch(**headers)[0], 403)
        self.assertEqual(self.fetch(token="invalid")[0], 403)
        self.assertEqual(self.fetch("/owner.py")[0], 404)
        self.assertEqual(self.fetch("/api/events?owner=1")[0], 404)
        self.assertEqual(len(self.source.posts), 1)

    def test_ticket_used_once_session_expires_owner_rechecked(self):
        ticket = self.server.ticket
        self.assertEqual(self.fetch(token=ticket)[0], 403)
        status, body = self.fetch("/api/open", ticket, "POST")
        self.assertEqual(status, 200)
        token = json.loads(body)["token"]
        self.assertEqual(self.fetch("/api/open", ticket, "POST")[0], 403)
        self.assertEqual(self.fetch(token=token, Origin="https://example.com")[0], 403)
        self.source.batches = [{"results": []}]
        status, body = self.fetch(token=token)
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body)["events"], [])
        self.assertNotIn(self.source.key.encode(), body)
        self.assertEqual(self.fetch(token=token)[0], 502)
        self.source.members["count"] = 2
        self.assertEqual(self.fetch(token=token)[0], 403)
        self.source.members["count"] = 1
        self.server.started -= 3601
        self.assertEqual(self.fetch(token=token)[0], 403)

    def test_expired_ticket(self):
        self.server.started -= 61
        self.assertEqual(self.fetch("/api/open", self.server.ticket, "POST")[0], 403)
