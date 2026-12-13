"""Run only via run_database.sh --isolated against its synthetic Auth fixtures."""

import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys
import time
import uuid

psql, socket = sys.argv[1:]
if not re.fullmatch(r"/tmp/worldniche-db-tests\.[A-Za-z0-9]+", socket):
    raise SystemExit("Use run_database.sh --isolated")
command = [psql, "-X", "-h", socket, "-p", "55433", "-U", "wn_test", "-d", "postgres",
           "-Atq", "-v", "ON_ERROR_STOP=1"]
owner = "00000000-0000-0000-0000-000000000001"
reader = "00000000-0000-0000-0000-000000000002"
anon = "set role anon;"


def login(user, session=None):
    claims = json.dumps({"sub": user, "session_id": session or "1" + user[1:]})
    return f"set role authenticated; set request.jwt.claims='{claims}';"


def run(sql):
    return subprocess.run(command, input=sql, text=True, check=True,
                          stdout=subprocess.PIPE, timeout=15).stdout.strip()


def call(client, expr):
    return json.loads(run(f"{client} select to_jsonb({expr});") or "null")


def denied(client, expr, state="42501"):
    run(f"""{client} do $$ begin
        perform {expr};
        raise exception 'Expected SQLSTATE {state}' using errcode='P0004';
    exception when sqlstate '{state}' then null; end $$;""")


def visit(country):
    key = str(uuid.uuid4())
    return dict(id=key, operation=str(uuid.uuid4()), revision=0,
                payload=dict(id=key, countryId=country, city="Private city", year=2022,
                             memory="Private note", createdAt=345, styles=["Art"], durationDays=30))


def sync(*changes):
    return f"public.sync_travel_visits('{owner}',0,'{json.dumps(changes)}')"


def removal(change):
    return sync(dict(id=change["id"], operation=str(uuid.uuid4()), revision=0, deleted=True))


def create(countries="array['MA','JP']", design="'atlas'", palette="'pine'", fmt="'portrait'"):
    return f"public.create_passport_link('{owner}',{countries},{design},{palette},{fmt})"


def preview(link, client=anon):
    return call(client, f"public.passport_link_preview('{link['token']}')")


def revoke(link, user=owner):
    return f"public.revoke_passport_link('{user}','{link['id']}')"


def race(first, second, rejected=None):
    """Check overlapping transactions via a confirmed lock wait, without time-based ordering."""
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as left, \
            subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             text=True) as right:
        left.stdin.write("set idle_in_transaction_session_timeout='12s'; begin;" + login(owner)
                         + f"select pg_backend_pid(); select {first};\n")
        left.stdin.flush()
        holder = int(left.stdout.readline())
        result = json.loads(left.stdout.readline())
        right.stdin.write("\\set VERBOSITY sqlstate\nset lock_timeout='12s';" + login(owner)
                          + f"select pg_backend_pid(); select ({second}) is not null;\n")
        right.stdin.close()
        waiter = int(right.stdout.readline())
        try:
            deadline = time.monotonic() + 6
            while run(f"select {holder}=any(pg_blocking_pids({waiter}));") != "t":
                if time.monotonic() > deadline or right.poll() is not None:
                    raise AssertionError("Racing requests did not serialize")
                time.sleep(0.02)
        finally:
            left.stdin.write("commit;\n")
            left.stdin.close()
        assert left.wait(timeout=10) == 0
        status = right.wait(timeout=10)
        if rejected:
            assert status and rejected in right.stderr.read()
        else:
            assert status == 0
        return result


sender = login(owner)
other = login(reader)
listing = f"public.my_passport_links('{owner}')"
assert call(sender, "public.export_my_data()")["passport_links"] == []
run(sender + "select public.ensure_private_account();")
call(other, "public.update_my_profile('Observer','leaf',true)")
first, repeat, japan, unshared = [visit(code) for code in ("MA", "MA", "JP", "BR")]
call(sender, sync(first, repeat, japan, unshared))

# Simulate a previously issued link while sharing is paused. Even a valid
# owner with synced visits cannot mint another link or open its preview.
prior_id = run(f"""insert into wn_private.passport_links(owner_id,token_hash,countries,design,palette,format)
    values ('{owner}',extensions.digest(repeat('a',64),'sha256'),array['MA'],'atlas','pine','portrait')
    returning id;""")
for client in [anon, sender, "set role service_role;"]:
    denied(client, "public.passport_link_preview(repeat('a',64))")
    denied(client, create())
    denied(client, create().replace("public.", "wn_private."))
prior_links = call(sender, listing)
assert [item["id"] for item in prior_links] == [prior_id]
assert call(sender, "public.export_my_data()")["passport_links"] == prior_links
assert call(sender, revoke({"id": prior_id})) is True and call(sender, listing) == []
print("PASS: migrations deny Passport creation and previews while owners can list, export and revoke.")

run((Path(__file__).resolve().parents[1] / "supabase" / "enable_passport_links.sql").read_text())
for expr in [listing, create(), f"public.revoke_passport_link('{owner}',gen_random_uuid())"]:
    denied(anon, expr)
    denied(other, expr)
    denied(login(owner, str(uuid.uuid4())), expr, "28000")
for role in [anon, sender, other, "set role service_role;"]:
    denied(role, "1 from wn_private.passport_links")
denied(sender, "wn_private.export_before_passport_links()")
assert run("select provolatile from pg_proc where oid='public.passport_link_preview(text)'::regprocedure;") == "v"

for invalid in ["null", "'{}'", "array[null]", "array['FR']", "array['MA','MA']", "array['MA',null]",
                "array['ma']", "array['MA','ZZ']", "array[['MA'],['JP']]", "array['<script>']",
                "array_fill('MA'::text,array[13])"]:
    denied(sender, create(invalid), "22023")
for field in ["design", "palette", "fmt"]:
    for invalid in ["null", "''", "'<img src=x>'"]:
        denied(sender, create(**{field: invalid}), "22023")

extra = ["BE", "CH", "CL", "DE", "DK", "GB", "NZ", "PE", "US", "ZA"]
call(sender, sync(*(visit(code) for code in extra)))
maximum = ["JP", "MA", *extra]
full = call(sender, create(f"array{maximum}"))
assert preview(full)["countries"] == sorted(maximum)
denied(sender, create(f"array{maximum + ['BR']}"), "22023")
assert call(sender, revoke(full)) is True

link = call(sender, create())
card = dict(countries=["JP", "MA"], design="atlas", palette="pine", format="portrait")
assert set(link) == set(card) | {"id", "expires_at", "token"}
assert re.fullmatch("[a-f0-9]{64}", link["token"])
managed = {**card, "id": link["id"], "expires_at": link["expires_at"]}
assert call(sender, listing) == [managed]
assert call(other, f"public.my_passport_links('{reader}')") == []
assert call(sender, "public.export_my_data()")["passport_links"] == [managed]
assert call(other, "public.export_my_data()")["passport_links"] == []
assert call(sender, "public.get_my_profile()") is None
assert call(sender, "public.list_friends()") == []
assert run("select count(*) from public.wn_explorations;") == "0"
assert run("select encode(token_hash,'hex') from wn_private.passport_links;") == hashlib.sha256(
    link["token"].encode()).hexdigest()
assert run("select expires_at-now() between interval '167 hours 59 minutes' and interval '168 hours'"
           " from wn_private.passport_links;") == "t"
for invalid in ["null", "''", "'/not-a-link'", "repeat('f',64)", "repeat('A',64)", "repeat('a',100000)"]:
    assert call(anon, f"public.passport_link_preview({invalid})") is None
rates = run("select count(*) from wn_private.rate_events;")
for recipient in [anon, other, anon, sender]:
    assert preview(link, recipient) == card
assert run("select count(*) from wn_private.rate_events;") == rates
assert call(other, revoke(link, reader)) is False
assert call(other, f"public.accept_invite('{link['token']}')") == {"status": "unavailable"}
assert preview(call(other, "public.create_invite()")) is None
assert call(other, "public.list_friends()") == []
assert preview(link) == card
print("PASS: narrow preview, independent invitation and profile access, owner-only inventory, digest and TTL.")

run(f"select public.moderate_user('{owner}','restrict');")
assert preview(link) is None
denied(sender, create())
run(f"select public.moderate_user('{owner}','restore');")
assert preview(link) is None
call(sender, "public.update_my_profile('Held name','sun',false)")
link = call(sender, create())
run(f"select public.moderate_user('{owner}','restrict');")
denied(sender, create())
run(f"select public.moderate_user('{owner}','restore');")
assert preview(link) is None and call(sender, listing) == []
link = call(sender, create())
separate = call(sender, create("array['JP']", "'stamps'", "'dusk'", "'story'"))
assert preview(separate) == dict(countries=["JP"], design="stamps", palette="dusk", format="story")
call(sender, removal(first))
assert preview(link) == card
raced = race(create(), removal(repeat))
assert preview(link) is None and preview(raced) is None
denied(sender, create(), "22023")
call(sender, sync(visit("MA")))
assert preview(link) is None and preview(raced) is None and preview(separate)
race(removal(unshared), create("array['BR']"), "22023")
assert call(sender, revoke(separate)) is True
assert call(sender, revoke(separate)) is False
assert preview(separate) is None and call(sender, listing) == []
assert run("select count(*) from wn_private.passport_links;") == "0"
print("PASS: private and social account restrictions, explicit revocation, repeat visits and both deletion races.")

# Capture and execute the same hosted cleanup statement, never any hosted operation.
expired = call(sender, create())
live = call(sender, create(palette="'clay'", design="'poster'", fmt="'square'"))
run(f"update wn_private.passport_links set expires_at=now() where id='{expired['id']}';")
assert preview(expired) is None
assert [item["id"] for item in call(sender, listing)] == [live["id"]]
run("""create schema cron;
create function cron.schedule(text,text,text) returns void language plpgsql as $$
begin execute $3; end $$;""")
run((Path(__file__).resolve().parents[1] / "supabase" / "maintenance.sql").read_text())
assert run("select count(*) from wn_private.passport_links;") == "1"
assert preview(live) == dict(countries=["JP", "MA"], design="poster", palette="clay", format="square")
run("update wn_private.rate_events set happened_at=now()-interval '25 hours';")
links = [live] + [call(sender, create()) for _ in range(8)]
links.append(race(create(), create(), "PT429"))
assert len({item["token"] for item in links}) == len(call(sender, listing)) == 10
for item in links:
    assert call(sender, revoke(item)) is True
for _ in range(10):
    assert call(sender, revoke(call(sender, create()))) is True
link = race(create(), create(), "PT429")
assert call(sender, "public.authorize_deletion()") == {"allowed": True}
assert preview(link) is None
denied(sender, listing)
denied(sender, create())
run(f"update public.wn_profiles set deleting_at=null where id='{owner}';")
assert preview(link) is None
run("update wn_private.rate_events set happened_at=now()-interval '25 hours';")
last = call(sender, create())
run(f"delete from auth.users where id='{owner}';")
assert preview(last) is None and run("select count(*) from wn_private.passport_links;") == "0"
print("PASS: scheduled cleanup, atomic active and daily limits, deletion quarantine and account cascade.")
