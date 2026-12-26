#!/usr/bin/env python3
"""Concurrent moderation checks against the disposable database only."""
import argparse
import json
import subprocess

from transaction_race import holding, race

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--psql', default='psql')
parser.add_argument('--socket', required=True)
parser.add_argument('--port', default='55433')
a = parser.parse_args()
command = [a.psql, '-X', '-h', a.socket, '-p', a.port, '-d', 'postgres', '-Atq', '-v', 'ON_ERROR_STOP=1']
user_id = '00000000-0000-0000-0000-000000000001'
claims = """set role authenticated;
set request.jwt.claims='{"sub":"00000000-0000-0000-0000-000000000001","session_id":"10000000-0000-0000-0000-000000000001"}';
"""
worker = 'set role service_role;\n'

def run(sql):
    return subprocess.run(command, input=sql, text=True, capture_output=True, check=True, timeout=10).stdout.strip()

def claim():
    return json.loads(run(worker + f"select public.claim_profile_checks('{user_id}',2);"))

def decision_sql(job):
    sql = worker
    if run("select to_regprocedure('public.reserve_profile_check(uuid,text,uuid,uuid)') is not null;") == 't':
        sql += f"select public.reserve_profile_check('{user_id}','name','{job['revision']}','{job['claim_token']}');\n"
    return sql + f"select public.finish_profile_check('{user_id}','name','{job['revision']}','{job['claim_token']}','approve');"

def decide(job):
    return json.loads(run(decision_sql(job)).splitlines()[-1])

run(claims + "select public.update_my_profile('Alice Initial','globe',false); select public.set_profile_check_consent(true);")
with holding(command, claims + "select public.update_my_profile('Alice Fresh','globe',false);"):
    assert claim() == [], 'A worker must skip a revision being edited'
fresh = claim()[0]
assert fresh['text'] == 'Alice Fresh', fresh
assert decide(fresh)['applied'] is True

run(claims + "select public.update_my_profile('Alice Claimed','globe',false);")
output, _ = race(command, worker + f"select public.claim_profile_checks('{user_id}',2);",
                 claims + "select public.update_my_profile('Alice Latest','globe',false);")
old = json.loads(output[0])[0]
assert old['text'] == 'Alice Claimed'
assert decide(old)['applied'] is False, 'A claimed snapshot cannot approve a later edit'
latest = claim()[0]
assert latest['text'] == 'Alice Latest' and latest['revision'] != old['revision']

def check_skipped():
    assert claim() == [], 'Workers must skip an in-progress consent change'

_, result = race(command, claims + 'select public.set_profile_check_consent(false);',
                 decision_sql(latest), while_held=check_skipped)
assert json.loads(result.splitlines()[-1])['applied'] is False, 'Revocation must invalidate in-flight approval'
assert claim() == []
run(f"delete from public.wn_profiles where id='{user_id}';")
print('PASS: moderation claims match locked revisions, concurrent edits invalidate stale approvals, and consent revocation wins.')
