#!/usr/bin/env python3
"""Exercise visit and ranking sync through real sessions in the disposable PostgreSQL cluster."""

import argparse
import json
from pathlib import Path
import subprocess
import time
import uuid

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--psql", required=True)
parser.add_argument("--socket", required=True)
args = parser.parse_args()
if not Path(args.socket).is_absolute() or not Path(args.socket).name.startswith("worldniche-db-tests."):
    parser.error("Use the disposable database harness")
command = [args.psql, "-X", "-h", args.socket, "-p", "55433", "-U", "wn_test",
           "-d", "postgres", "-Atq", "-v", "ON_ERROR_STOP=1"]


def uid():
    return str(uuid.uuid4())


owner, phone_session, duo_session, friend, friend_session = [uid() for _ in range(5)]


def authenticated(user, session):
    claims = json.dumps({"sub": user, "session_id": session})
    return f"set role authenticated; set request.jwt.claims='{claims}';\n"


phone = authenticated(owner, phone_session)
duo = authenticated(owner, duo_session)
other = authenticated(friend, friend_session)


def run(sql):
    result = subprocess.run(command, input=sql, text=True, check=True, stdout=subprocess.PIPE, timeout=10)
    return result.stdout.strip()


def call(client, expression):
    return json.loads(run(client + f"select {expression};"))


def denied(client, expression, state="42501"):
    run(client + f"""do $$ begin
        perform {expression};
        raise exception 'Expected SQLSTATE {state}';
    exception when sqlstate '{state}' then null; end $$;""")


def change(visit, base, country=None, memory=""):
    row = dict(id=visit, revision=base, operation=uid(), deleted=country is None)
    if country is not None:
        row["payload"] = dict(id=visit, countryId=country, createdAt=500, city="", styles=[], memory=memory)
    return row


def rank(base, *ids):
    return dict(revision=base, operation=uid(), ids=list(ids))


def request(*changes, order=None, since=0, user=owner):
    ranking = "null" if order is None else f"'{json.dumps(order)}'"
    return f"public.sync_travel_visits('{user}',{since},'{json.dumps(changes)}',{ranking})"


def race(first, second, *, expected_sqlstate=None):
    # Check the actual PostgreSQL lock wait before committing. This guarantees
    # overlap even on a slow runner and avoids relying on a sleep to win a race.
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as left, \
            subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as right:
        left.stdin.write("set idle_in_transaction_session_timeout='10s'; begin;\n" + phone
                         + f"select pg_backend_pid(); select {first};\n")
        left.stdin.flush()
        holder = int(left.stdout.readline())
        winner = json.loads(left.stdout.readline())
        statement = f"select {second};"
        if expected_sqlstate:
            statement = f"""do $$ begin
                perform {second};
                raise exception 'Expected SQLSTATE {expected_sqlstate}';
            exception when sqlstate '{expected_sqlstate}' then null; end $$;
            select 'null'::jsonb;"""
        right.stdin.write("set lock_timeout='10s';\n" + duo + f"select pg_backend_pid(); {statement}\n")
        right.stdin.close()
        waiter = int(right.stdout.readline())
        try:
            deadline = time.monotonic() + 5
            while run(f"select {holder}=any(pg_blocking_pids({waiter}));") != "t":
                if time.monotonic() > deadline or right.poll() is not None:
                    raise AssertionError("Second device did not serialize behind first device")
                time.sleep(0.02)
        finally:
            left.stdin.write("commit;\n")
            left.stdin.close()
        follower = json.loads(right.stdout.readline())
        assert left.wait(timeout=10) == right.wait(timeout=10) == 0
        return winner, follower


def check_visit_races():
    visit = uid()
    create = request(change(visit, 0, "FR", "First"))
    a, b = race(create, create)
    assert a == b and len(b["rows"]) == 1 and b["rows"][0]["revision"] == 1
    a, b = race(request(change(visit, 1, "FR", "First phone"), order=rank(0, "FR")),
                request(change(visit, 1, "FR", "Stale edit"), order=rank(0)))
    assert a == b and b["receipts"][0]["payload"]["memory"] == "First phone"
    assert b["ranking"]["ids"] == ["FR"] and b["ranking"]["revision"] == 1
    a, b = race(request(change(visit, 2)), request(change(visit, 2, "FR", "Late edit")))
    assert a == b and b["receipts"][0]["deleted"] and b["receipts"][0]["payload"] is None
    assert b["ranking"]["ids"] == [] and b["ranking"]["revision"] == 2
    assert call(duo, create) == b


def check_ranking_sync():
    visits = {code: uid() for code in ("JP", "US", "MA", "FR")}
    rows = [change(id_, 0, code) for code, id_ in visits.items()]
    initial = rank(2, "MA", "FR", "JP", "US")
    saved = call(phone, request(*rows, order=initial))
    assert saved["ranking"] == {**initial, "revision": 3}
    restored = call(duo, request())
    assert restored["owner"] == owner and restored["ranking"] == saved["ranking"]
    assert [row["id"] for row in restored["rows"] if not row["deleted"]] == list(visits.values())
    versions = {row["id"]: row["revision"] for row in restored["rows"]}
    cursor = max(versions.values())

    # A rank-only operation carries no visit writes. It must reach a device
    # already at the latest visit cursor and survive a lost reply verbatim.
    move = rank(3, "JP", "US", "FR", "MA")
    retry = request(order=move, since=cursor)
    acknowledged = call(phone, retry)
    assert acknowledged["ranking"] == {**move, "revision": 4}
    assert acknowledged["rows"] == acknowledged["receipts"] == []
    assert call(phone, retry) == call(duo, request(since=cursor)) == acknowledged
    assert call(duo, "public.export_my_data()")["travel_ranking"] == move["ids"]

    # Both devices saw revision four. Preserve the winner and return its
    # distinct operation to the stale device, including on offline retry.
    unrank = rank(4, "US", "JP", "FR")
    offline = request(order=rank(4, "FR", "US", "MA", "JP"), since=cursor)
    a, b = race(request(order=unrank, since=cursor), offline)
    assert a == b and b["ranking"] == {**unrank, "revision": 5}
    assert call(duo, offline) == call(phone, retry) == b
    resolved = rank(5, "FR", "US", "MA", "JP")
    accepted = call(duo, request(order=resolved, since=cursor))
    assert accepted["ranking"] == {**resolved, "revision": 6}
    assert call(phone, request(since=cursor)) == accepted
    for invalid in [rank(6, "US", "US"), rank(6, "XX"), rank(6, None), rank(6, *["FR"] * 196)]:
        denied(duo, request(order=invalid), "22023")
    assert call(phone, request(since=cursor)) == accepted

    # Deleting the only trip known locally must keep a country ranked when
    # another device already committed a repeat trip. No implicit reorder.
    repeat = uid()
    second_trip = call(duo, request(change(repeat, 0, "FR"), since=cursor))["receipts"][0]
    original = visits["FR"]
    result = call(phone, request(change(original, versions[original]), since=cursor))
    assert result["ranking"] == accepted["ranking"] and second_trip in result["rows"]

    # Rank-first and delete-first transactions must both exclude the final
    # deleted country, while preserving the relative order of survivors.
    reorder = request(order=rank(6, "MA", "US", "FR", "JP"))
    a, b = race(reorder, request(change(repeat, second_trip["revision"])))
    assert a["ranking"]["ids"] == ["MA", "US", "FR", "JP"]
    assert b["ranking"]["ids"] == ["MA", "US", "JP"] and b["ranking"]["revision"] == 8
    assert call(phone, reorder)["ranking"] == b["ranking"]
    jp = visits["JP"]
    stale = request(order=rank(8, "JP", "US", "MA"))
    a, b = race(request(change(jp, versions[jp])), stale)
    assert a["ranking"] == b["ranking"] and b["ranking"]["ids"] == ["MA", "US"]
    assert b["ranking"]["revision"] == 9
    assert call(duo, stale)["ranking"] == b["ranking"]

    # In a combined batch, a valid operation can be acknowledged with fewer
    # IDs when a country has lost all visits. Later travel never restores a rank.
    ma = visits["MA"]
    combined = rank(9, "MA", "FR", "US", "JP", "IT")
    deleted = call(phone, request(change(ma, versions[ma]), order=combined))
    assert deleted["ranking"] == {**combined, "ids": ["US"], "revision": 10}
    later = call(duo, request(change(uid(), 0, "FR"), change(uid(), 0, "JP")))
    assert later["ranking"] == deleted["ranking"]
    assert call(phone, stale)["ranking"] == later["ranking"]
    cleared = call(phone, request(order=rank(10)))["ranking"]
    assert cleared["ids"] == [] and cleared["revision"] == 11
    assert call(duo, request(order=combined))["ranking"] == cleared
    final = call(duo, request(order=rank(11, "JP", "US")))["ranking"]
    assert final["ids"] == ["JP", "US"] and final["revision"] == 12
    return visits["US"], final


def check_passport_races(visit):
    def grant():
        version = call(duo, f"public.friend_passports('{owner}')")["passports"][0]["version"]
        return f"public.share_passport_visit('{owner}','{friend}','{version}','{visit}','US')"

    call(phone, grant())
    stamp = call(phone, f"public.friend_passports('{owner}')")["passports"][0]["sent"][0]["id"]
    # A send from a second device that waits behind a revoke must not
    # republish the trip, even with the version from just before the revoke.
    race(f"public.revoke_passport_visit('{owner}','{stamp}')", grant(), expected_sqlstate="PT409")
    assert call(other, f"public.friend_passports('{friend}')")["passports"][0]["received"] == []
    old = grant()
    race(old, f"public.remove_friend('{friend}')")
    assert call(other, f"public.friend_passports('{friend}')")["passports"] == []
    run(f"insert into public.wn_friendships(user_low,user_high) values ('{low}','{high}');")
    denied(duo, old, "PT409")
    assert call(other, f"public.friend_passports('{friend}')")["passports"][0]["received"] == []


def check_profile_stamp_races():
    select_stamp = f"public.set_profile_stamps('{owner}',array['IT'])"
    read = f"public.profile_stamps('{owner}')"
    for delete_first in [False, True]:
        visit = uid()
        row = call(phone, request(change(visit, 0, "IT")))["receipts"][0]
        assert call(duo, read) == {"featured": []}, "A return reinstated a stamp"
        remove = request(change(visit, row["revision"]))
        if delete_first:
            race(remove, select_stamp, expected_sqlstate="22023")
        else:
            saved, _ = race(select_stamp, remove)
            assert saved == {"featured": ["IT"]}
        assert call(duo, read) == {"featured": []}


def check_isolation(shared_visit_id, final):
    # Same visit UUID on two accounts, even between friends, must never join
    # either the ranking or its underlying visit to the other account.
    assert call(other, request(user=friend))["ranking"] is None
    hidden = call(other, "public.export_my_data()")
    assert hidden["travel_ranking"] == hidden["travel_visits"] == []
    assert call(other, "public.list_friends()")[0]["country_ids"] == []
    denied(other, request(order=rank(12)))
    denied(other, "1 from wn_private.travel_rankings")
    denied(authenticated(owner, friend_session), request(), "28000")
    foreign = call(other, request(change(shared_visit_id, 0, "MA"), order=rank(0, "US", "MA"), user=friend))
    assert foreign["ranking"]["ids"] == ["MA"] and len(foreign["rows"]) == 1
    assert call(phone, request())["ranking"] == final
    run(f"delete from auth.sessions where id='{phone_session}';")
    denied(phone, request(order=rank(12)), "28000")
    assert call(duo, request())["ranking"] == final
    replacement = uid()
    run(f"insert into auth.sessions values ('{replacement}','{owner}');")
    fresh = call(authenticated(owner, replacement), request())
    assert fresh["ranking"] == final and fresh["owner"] == owner
    assert call(other, request(user=friend)) == {**foreign, "receipts": []}


run(f"""insert into auth.users values ('{owner}','travel@fixture.invalid',now()),
    ('{friend}','other-traveler@fixture.invalid',now());
    insert into auth.sessions values ('{phone_session}','{owner}'), ('{duo_session}','{owner}'),
    ('{friend_session}','{friend}');""")
try:
    for identity in (phone, other):
        call(identity, "public.update_my_profile('Traveler','globe',true)")
    low, high = sorted([owner, friend])
    run(f"insert into public.wn_friendships(user_low,user_high) values ('{low}','{high}');")
    check_visit_races()
    visit_id, final_order = check_ranking_sync()
    check_passport_races(visit_id)
    check_profile_stamp_races()
    check_isolation(visit_id, final_order)
finally:
    run(f"delete from auth.users where id in ('{owner}','{friend}');")
print("PASS: simultaneous visit retries converge, stale edits preserve the winning revision and ranking, deletion wins.")
print("PASS: concurrent passport revocation, stale sends, removal and reconnection never reopen a grant.")
print("PASS: independent phone and Duo sessions, rank-only refresh, offline retries, both delete races, repeat visits, private restore and revocation.")
print("PASS: profile stamp selection and final visit deletion serialize in both orders.")
