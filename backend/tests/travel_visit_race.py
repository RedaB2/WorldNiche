#!/usr/bin/env python3
"""Race two authenticated phones in the disposable local PostgreSQL cluster."""

import argparse
import json
from pathlib import Path
import subprocess
import uuid

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--psql", required=True)
parser.add_argument("--socket", required=True)
args = parser.parse_args()
if not Path(args.socket).is_absolute() or not Path(args.socket).name.startswith("worldniche-db-tests."):
    parser.error("Use the disposable database harness")
command = [args.psql, "-h", args.socket, "-p", "55433", "-U", "wn_test",
           "-d", "postgres", "-Atq", "-v", "ON_ERROR_STOP=1"]
owner, session, visit = [str(uuid.uuid4()) for _ in range(3)]
claims = json.dumps({"sub": owner, "session_id": session})
authenticated = f"set role authenticated; set request.jwt.claims='{claims}';\n"


def run(sql):
    result = subprocess.run(command, input=sql, text=True, check=True, stdout=subprocess.PIPE, timeout=10)
    return result.stdout.strip()


def request(base, memory=None, order=None):
    change = dict(id=visit, revision=base, operation=str(uuid.uuid4()), deleted=memory is None)
    if memory is not None:
        change["payload"] = dict(id=visit, countryId="FR", createdAt=500, city="", styles=[], memory=memory)
    rank = "null"
    if order is not None:
        rank = "'" + json.dumps(dict(revision=0, operation=str(uuid.uuid4()), ids=order)) + "'"
    return f"select public.sync_travel_visits('{owner}',0,'{json.dumps([change])}',{rank});"


def race(first, second):
    # Hold the first transaction open while the other device starts syncing.
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as process:
        process.stdin.write("begin;\n" + authenticated + first + "\nselect 'ready'; select pg_sleep(0.5); commit;\n")
        process.stdin.close()
        left = json.loads(process.stdout.readline())
        assert process.stdout.readline().strip() == "ready"
        right = json.loads(run(authenticated + second))
        assert process.wait(timeout=10) == 0
    return left, right


run(f"insert into auth.users values ('{owner}','travel@fixture.invalid',now());"
    f"insert into auth.sessions values ('{session}','{owner}');"
    + authenticated + "select public.update_my_profile('Traveler','globe',false);")
try:
    create = request(0, "First")
    a, b = race(create, create)
    assert a == b and len(b["rows"]) == 1 and b["rows"][0]["revision"] == 1
    a, b = race(request(1, "First phone", ["FR"]), request(1, "Stale edit", []))
    assert a == b and b["receipts"][0]["payload"]["memory"] == "First phone"
    assert b["ranking"]["ids"] == ["FR"] and b["ranking"]["revision"] == 1
    a, b = race(request(2), request(2, "Late edit"))
    assert a == b and b["receipts"][0]["deleted"] and b["receipts"][0]["payload"] is None
    assert b["ranking"]["ids"] == []
    assert json.loads(run(authenticated + create)) == b
finally:
    run(f"delete from auth.users where id='{owner}';")
print("PASS: simultaneous visit retries converge, stale edits preserve the winning revision and ranking, deletion wins.")
