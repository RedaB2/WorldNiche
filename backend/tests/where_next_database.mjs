// Exercise the real handler, session checks, grants, reservations and export
// through a small PostgREST adapter. Only the provider returns canned picks.
import assert from "node:assert/strict";
import {execFile} from "node:child_process";
import {readFileSync} from "node:fs";
import {createHandler} from "../supabase/functions/where-next/handler.ts";

const [psql, socket] = process.argv.slice(2);
assert.match(socket, /^\/tmp\/worldniche-db-tests\.[A-Za-z0-9]+$/);
const run = (sql, payload = {}) => new Promise((resolve, reject) => {
  const child = execFile(psql, ["-XAtq", "-h", socket, "-p", "55433", "-U", "wn_test", "-d", "postgres",
    "-v", "ON_ERROR_STOP=1", "-v", "input=" + JSON.stringify(payload)], {timeout: 15000},
  (err, out) => err ? reject(err) : resolve(out.trim()));
  child.stdin.end(sql);
});

const alice = crypto.randomUUID(), bob = crypto.randomUUID();
const sessions = new Map([[alice, crypto.randomUUID()], [bob, crypto.randomUUID()]]);
const user = id => `set role authenticated; set request.jwt.claims='{"sub":"${id}","session_id":"${sessions.get(id)}"}';\n`;
for (const [owner, session] of sessions) {
  await run(`insert into auth.users values ('${owner}','${owner}@test.invalid',now());
    insert into auth.sessions values ('${session}','${owner}');
    ${user(owner)}select public.ensure_private_account();`);
}
await assert.rejects(run("set role anon; select public.where_next_access(null,'status',null);"), /permission denied/);
await assert.rejects(run(user(bob) + "select * from wn_private.where_next"), /permission denied/);
await assert.rejects(run(user(bob) + "select public.where_next_cache(null,null,null,null,null,null)"), /permission denied/);

const config = {supabaseURL: "https://fixture.supabase.co", enabled: true,
  publicKey: "fixture-public", serviceKey: "fixture-service", openaiKey: "fixture-provider"};
const countries = ["PY", "MA", "LA", "BE", "KR", "PL", "ZA", "TR"];
let duringRequest, providerCalls = 0;
const handler = createHandler(config, async (url, {headers, body}) => {
  const payload = JSON.parse(body);
  if (url === "https://api.openai.com/v1/responses") {
    providerCalls++;
    if (duringRequest) await duringRequest();
    return Response.json({status: "completed", output: [{type: "message", role: "assistant", status: "completed",
      content: [{type: "output_text", text: JSON.stringify({countries})}]}]});
  }
  const endpoint = config.supabaseURL + "/rest/v1/rpc/";
  const token = headers.Authorization.slice(7);
  if (url === endpoint + "where_next_access" && sessions.has(token)) {
    try {
      const output = await run(user(token) + `
        select public.where_next_access(p_owner,p_action,p_version)
        from jsonb_to_record(:'input') as t(p_owner uuid,p_action text,p_version uuid)`, payload);
      return Response.json(JSON.parse(output));
    } catch (error) {
      if (/Please sign in again/.test(error.message)) return Response.json({code: "28000"}, {status: 401});
      if (/Unavailable/.test(error.message)) return Response.json({code: "42501"}, {status: 403});
      throw error;
    }
  }
  assert.equal(url, endpoint + "where_next_cache");
  assert.equal(token, config.serviceKey);
  return Response.json(JSON.parse(await run(`set role service_role;
    select public.where_next_cache(p_owner,p_session,p_version,p_hash,p_claim,p_countries)
    from jsonb_to_record(:'input') as t(p_owner uuid,p_session uuid,p_version uuid,p_hash text,p_claim uuid,p_countries text[])`, payload)));
});

const send = (owner, action, extra = {}) => handler(new Request(config.supabaseURL, {
  method: "POST", headers: {Authorization: "Bearer " + owner}, body: JSON.stringify({action, owner, ...extra}),
}));
async function ok(response) {
  assert.equal(response.status, 200);
  return await response.json();
}
const profile = {answers: ["roam", "plan", "social", "wild"], interests: ["Food"],
  visited: [], visits: [], favorites: [], bottom: [], likes: [], passes: []};
const refresh = (owner, version, changes = {}) => send(owner, "refresh", {version, profile: {...profile, ...changes}});
const backup = async owner => JSON.parse(await run(user(owner) + "select public.export_my_data()"));
const cool = owner => run(`update wn_private.where_next_charges set charged_at=charged_at-interval '11 minutes'
  where owner_id='${owner}'`);

const start = await ok(await send(alice, "status"));
assert.equal(start.enabled, false);
assert.equal((await send(bob, "status", {owner: alice})).status, 403);
assert.equal((await refresh(alice, start.version)).status, 409);
const grant = await ok(await send(alice, "enable", {version: start.version}));
assert.notEqual(grant.version, start.version);
assert.equal((await send(alice, "enable", {version: start.version})).status, 409);
assert.equal((await refresh(bob, grant.version)).status, 409);
assert.equal(providerCalls, 0);

// Overlapping refreshes share one charge. Depending on scheduling the second
// caller gets a cached result or waits until another background check.
const pair = await Promise.all([refresh(alice, grant.version), refresh(alice, grant.version)]);
assert.ok(pair.some(r => r.status === 200) && pair.every(r => [200, 429].includes(r.status)));
assert.equal(providerCalls, 1);
const result = await ok(await refresh(alice, grant.version));
assert.deepEqual(result.countries, countries);
assert.deepEqual(await ok(await refresh(alice, grant.version)), result);
assert.equal(providerCalls, 1);
const exported = await backup(alice);
assert.deepEqual(exported.where_next.countries, countries);
assert.equal(Math.floor(Date.parse(exported.where_next.expires_at) / 1000), result.expiresAt);
assert.equal(exported.where_next.fingerprint, undefined);
assert.ok("sent_postcards" in exported);
assert.equal((await backup(bob)).where_next.countries, null);

const changed = {passes: ["FR"]};
assert.equal((await refresh(alice, grant.version, changed)).status, 429);
assert.equal((await backup(alice)).where_next.countries, null);
await cool(alice);
duringRequest = async () => { await ok(await send(alice, "disable")); };
assert.equal((await refresh(alice, grant.version, changed)).status, 409);
duringRequest = null;
assert.equal((await refresh(alice, grant.version)).status, 409);
assert.equal((await send(alice, "enable", {version: grant.version})).status, 409);
assert.equal((await backup(alice)).where_next.enabled_at, null);
assert.equal((await backup(alice)).where_next.countries, null);
assert.equal(providerCalls, 2);
await cool(alice);
const status = await ok(await send(alice, "status"));
const next = await ok(await send(alice, "enable", {version: status.version}));
assert.equal((await refresh(alice, next.version)).status, 429);
assert.equal(providerCalls, 2);

// Delete the account but preserve anonymous charges against the global cap.
await run(`delete from auth.users where id='${alice}'`);
assert.equal(await run("select count(*) from wn_private.where_next_charges where owner_id is null"), "2");
assert.equal(await run(`select count(*) from wn_private.where_next where owner_id='${alice}'`), "0");
assert.equal((await send(alice, "status")).status, 401);
const other = await ok(await send(bob, "status"));
const second = await ok(await send(bob, "enable", {version: other.version}));
await run("insert into wn_private.where_next_charges select null,now() from generate_series(1,18)");
assert.equal((await refresh(bob, second.version)).status, 429);
assert.equal(providerCalls, 2);
await run("update wn_private.where_next_charges set charged_at=now()-interval '25 hours'");
await ok(await refresh(bob, second.version));
assert.equal(providerCalls, 3);

// Exercise the real maintenance body. A stale shortlist is never served even
// before cleanup and replacement cannot publish after session invalidation.
const maintenance = readFileSync(new URL("../supabase/maintenance.sql", import.meta.url), "utf8").split("$job$")[1];
await run(`update wn_private.where_next set expires_at=now()-interval '1 second' where owner_id='${bob}'`);
const expired = (await backup(bob)).where_next;
assert.equal(expired.countries, null);
assert.equal(expired.expires_at, null);
assert.ok(expired.enabled_at);
assert.equal((await refresh(bob, second.version)).status, 429);
await run(maintenance);
assert.equal(await run("select count(*) from wn_private.where_next_charges"), "1");
assert.equal(await run("select count(*) from wn_private.where_next where countries is not null"), "0");
assert.equal((await backup(bob)).where_next.countries, null);
await cool(bob);
duringRequest = () => run(`delete from auth.sessions where user_id='${bob}'`);
assert.equal((await refresh(bob, second.version)).status, 409);
assert.equal((await send(bob, "status")).status, 401);
assert.equal(providerCalls, 4);
console.log("PASS: authenticated Where next Edge and PostgreSQL integration, races, export, retention and budgets.");
