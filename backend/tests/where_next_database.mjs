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

const [alice, bob, carol, dan, eve] = Array.from({length: 5}, () => crypto.randomUUID());
const sessions = new Map([alice, bob, carol, dan, eve].map(owner => [owner, crypto.randomUUID()]));
const user = id => `set role authenticated; set request.jwt.claims='{"sub":"${id}","session_id":"${sessions.get(id)}"}';\n`;
for (const [owner, session] of sessions) {
  await run(`insert into auth.users values ('${owner}','${owner}@test.invalid',now());
    insert into auth.sessions values ('${session}','${owner}');
    ${user(owner)}select public.ensure_private_account();`);
}
await assert.rejects(run("set role anon; select public.where_next_access(null,'status',null);"), /permission denied/);
await assert.rejects(run(user(bob) + "select * from wn_private.where_next"), /permission denied/);
await assert.rejects(run(user(bob) + "select public.where_next_cache(null,null,null,null,null,null)"), /permission denied/);
assert.equal(await run(`set role service_role;
  select public.where_next_cache(null,null,null,repeat('a',64),null,null)->>'status'`), "stale");
for (const role of ["anon", "authenticated"]) {
  await assert.rejects(run(`set role ${role}; select public.where_next_cache(null,null,null,null,null,null,'{}',null)`), /permission denied/);
  await assert.rejects(run(`set role ${role}; select * from wn_private.where_next_charges`), /permission denied/);
}

const config = {supabaseURL: "https://fixture.supabase.co", enabled: true,
  publicKey: "fixture-public", serviceKey: "fixture-service", openaiKey: "fixture-provider"};
const countries = ["PY", "MA", "LA", "BE", "KR", "PL", "ZA", "TR"];
const usage = {input_tokens: 1101, output_tokens: 28};
let duringRequest, providerCalls = 0, providerUsage = usage;
const handler = createHandler(config, async (url, {headers, body}) => {
  const payload = JSON.parse(body);
  if (url === "https://api.openai.com/v1/responses") {
    providerCalls++;
    if (duringRequest) await duringRequest();
    return Response.json({status: "completed", usage: providerUsage, output: [{type: "message", role: "assistant", status: "completed",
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
      if (/Please wait before trying again/.test(error.message)) return Response.json({code: "P0001"}, {status: 400});
      throw error;
    }
  }
  assert.equal(url, endpoint + "where_next_cache");
  assert.equal(token, config.serviceKey);
  return Response.json(JSON.parse(await run(`set role service_role;
    select public.where_next_cache(p_owner,p_session,p_version,p_hash,p_claim,p_countries,p_usage,p_rank_hash)
    from jsonb_to_record(:'input') as t(p_owner uuid,p_session uuid,p_version uuid,p_hash text,p_claim uuid,
      p_countries text[],p_usage jsonb,p_rank_hash text)`, payload)));
});

const send = (owner, action, extra = {}) => handler(new Request(config.supabaseURL, {
  method: "POST", headers: {Authorization: "Bearer " + owner}, body: JSON.stringify({action, owner, ...extra}),
}));
async function ok(response) {
  assert.equal(response.status, 200);
  return await response.json();
}
async function limited(response, min, max) {
  assert.equal(response.status, 429);
  assert.deepEqual(await response.json(), {error: "try_later"});
  const seconds = Number(response.headers.get("Retry-After"));
  assert.ok(Number.isInteger(seconds) && seconds >= min && seconds <= max, `Unexpected retry delay ${seconds}`);
}
const profile = {answers: ["roam", "plan", "social", "wild"], interests: ["Food"],
  visited: [], visits: [], favorites: [], bottom: [], likes: [], passes: []};
const refresh = (owner, version, changes = {}) => send(owner, "refresh", {version, profile: {...profile, ...changes}});
const backup = async owner => JSON.parse(await run(user(owner) + "select public.export_my_data()"));
const cool = owner => run(`update wn_private.where_next_charges set charged_at=charged_at-interval '11 minutes'
  where owner_id='${owner}';
  update wn_private.rate_events set happened_at=happened_at-interval '11 minutes' where user_id='${owner}'`);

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
assert.equal(result.usage, undefined);
assert.equal(await run("select input_tokens,output_tokens,cost_microusd from wn_private.where_next_charges"), "1101|28|290");
assert.deepEqual(await ok(await refresh(alice, grant.version)), result);
assert.equal(providerCalls, 1);
const exported = await backup(alice);
assert.deepEqual(exported.where_next.countries, countries);
assert.equal(Math.floor(Date.parse(exported.where_next.expires_at) / 1000), result.expiresAt);
assert.equal(exported.where_next.fingerprint, undefined);
assert.deepEqual(Object.keys(exported.where_next).sort(), ["countries", "enabled_at", "expires_at"]);
assert.ok("sent_postcards" in exported);
assert.equal((await backup(bob)).where_next.countries, null);

const changed = {passes: ["FR"]};
await limited(await refresh(alice, grant.version, changed), 540, 600);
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
await limited(await refresh(alice, next.version), 23 * 3600, 86400);
assert.equal(providerCalls, 2);

// Delete the account but preserve anonymous charges against the global cap.
await run(`delete from auth.users where id='${alice}'`);
assert.equal(await run("select count(*) from wn_private.where_next_charges where owner_id is null"), "2");
assert.equal(await run("select count(*) from wn_private.where_next_charges where cost_microusd=290"), "1");
assert.equal(await run(`select count(*) from wn_private.where_next where owner_id='${alice}'`), "0");
assert.equal((await send(alice, "status")).status, 401);
const other = await ok(await send(bob, "status"));
const second = await ok(await send(bob, "enable", {version: other.version}));
// Isolate the daily count cap from the separate burst and spend limits.
await run(`insert into wn_private.where_next_charges(charged_at,input_tokens,output_tokens)
  select now()-interval '2 minutes',1101,28 from generate_series(1,18)`);
await limited(await refresh(bob, second.version), 23 * 3600, 86400);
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
duringRequest = null;

// Two different accounts race for the last global slot. Both have room in their own quota.
async function personalize(owner) {
  const {version} = await ok(await send(owner, "status"));
  const grant = await ok(await send(owner, "enable", {version}));
  return {owner, request: changes => refresh(owner, grant.version, changes)};
}
const accounts = await Promise.all([carol, dan].map(personalize));
async function race(changes, min, max) {
  const before = providerCalls;
  const results = await Promise.all(accounts.map(account => account.request(changes)));
  const winner = results.findIndex(response => response.status === 200);
  assert.notEqual(winner, -1);
  await limited(results[1 - winner], min, max);
  assert.equal(providerCalls, before + 1);
  return [accounts[winner], accounts[1 - winner]];
}
await run(`update wn_private.where_next_charges set charged_at=now()-interval '25 hours';
  insert into wn_private.where_next_charges(charged_at,input_tokens,output_tokens)
  select now(),1101,28 from generate_series(1,4)`);
const [cached, waiting] = await race({}, 1, 60);
// Cached requests avoid generation but still respect the account refresh burst limit.
for (let i = 1; i < 8; i++) await ok(await cached.request());
await limited(await cached.request(), 1, 60);
await ok(await send(cached.owner, "status"));
assert.equal(providerCalls, 5);

// A timeout consumes the full reservation. Even immediate retries cannot call again.
await run("update wn_private.where_next_charges set charged_at=charged_at-interval '2 minutes'");
duringRequest = () => { throw new Error("Synthetic provider timeout"); };
assert.equal((await waiting.request()).status, 503);
duringRequest = null;
await limited(await waiting.request(), 540, 600);
assert.equal(providerCalls, 6);
assert.equal(await run(`select cost_microusd from wn_private.where_next_charges where owner_id='${waiting.owner}'`), "3000");

// Retain the failed call and three anonymous holds. Only one more $0.003 hold fits.
for (const {owner} of accounts) await cool(owner);
await run(`update wn_private.where_next_charges set charged_at=now()-interval '25 hours' where input_tokens is not null;
  insert into wn_private.where_next_charges(charged_at) select now()-interval '2 minutes' from generate_series(1,3)`);
providerUsage = undefined;
const [last] = await race(changed, 23 * 3600, 86400);
assert.equal(await run(`select sum(cost_microusd) from wn_private.where_next_charges
  where charged_at>now()-interval '24 hours'`), "15000");
await ok(await last.request(changed));
assert.equal((await ok(await send(last.owner, "disable"))).enabled, false);
assert.equal(providerCalls, 7);

// A changed ranking can replace a completed list immediately, but never exceed two calls.
await run("update wn_private.where_next_charges set charged_at=now()-interval '25 hours'");
providerUsage = usage;
const ranked = await personalize(eve);
const ranking = {visited: ["FR", "JP"], ranking: ["FR", "JP"], favorites: undefined, bottom: undefined};
await ok(await ranked.request(ranking));
await ok(await ranked.request({...ranking, ranking: ["JP", "FR"]}));
await limited(await ranked.request(ranking), 23 * 3600, 86400);
assert.equal(providerCalls, 9);
await run("update wn_private.where_next_charges set charged_at=now()-interval '25 hours'");
await ok(await ranked.request(ranking));
await limited(await ranked.request({...ranking, ...changed}), 540, 600);
assert.equal(await run(`select rank_hash is null from wn_private.where_next where owner_id='${eve}'`), "t");
assert.equal(providerCalls, 10);
console.log("PASS: Where next authentication, concurrent quotas, usage, failure holds, export and retention.");
