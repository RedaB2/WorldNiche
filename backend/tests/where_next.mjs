// All upstreams are synthetic. The database suite also runs this same handler
// with real Postgres functions in its disposable cluster.
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {test} from "node:test";
import {discoveryEdition} from "../scripts/where_next_discovery.mjs";
import {createHandler} from "../supabase/functions/where-next/handler.ts";
import {catalog} from "../supabase/functions/where-next/shortlist.ts";

const config = {
  supabaseURL: "https://fixture.supabase.co", enabled: true, publicKey: "fixture-public",
  serviceKey: "fixture-service", openaiKey: "fixture-provider",
};
const owner = crypto.randomUUID(), session = crypto.randomUUID(), version = crypto.randomUUID();
const enabled = {owner, version, enabled: true, session};
const claim = crypto.randomUUID();
const profile = {
  answers: ["linger", "plan", "quiet", "streets"], interests: ["Food", "History"], budget: 2,
  visited: ["CN", "JP"], favorites: ["JP"], bottom: ["CN"],
  visits: [{country: "JP", styles: ["Food"], rating: 5, repeated: true}], likes: ["FI"], passes: ["US"],
};
const refresh = {action: "refresh", owner, version, profile};
const countries = ["FR", "SI", "MA", "MY", "PT", "FI", "KR", "LA"];
const ready = {status: "ready", countries, expiresAt: Math.floor(Date.now() / 1000) + 300};
const message = text => ({type: "message", role: "assistant", status: "completed", content: [{type: "output_text", text}]});
const complete = value => ({status: "completed", output: [message(JSON.stringify(value))]});
const json = (value, status = 200) => value instanceof Response ? value : Response.json(value, {status});

function fixture(options = {}) {
  const providers = [], reservations = [], finishes = [], calls = [];
  const handler = createHandler({...config, ...options.settings}, async (url, init) => {
    const body = JSON.parse(init.body);
    calls.push({url, ...init});
    if (url === "https://api.openai.com/v1/responses") {
      providers.push(body);
      if (options.fail) throw new Error("private upstream detail");
      return json(options.recommend ? complete({countries: options.recommend(JSON.parse(body.input))}) : options.result ?? complete({countries}));
    }
    if (url === config.supabaseURL + "/rest/v1/rpc/where_next_access") return json(options.state ?? enabled);
    if (url === config.supabaseURL + "/rest/v1/rpc/where_next_cache") {
      if (body.p_claim === null) {
        reservations.push(body);
        return json(options.reserve ?? {status: "reserved", claim});
      }
      finishes.push(body);
      return json(options.finish ?? {...ready, countries: body.p_countries});
    }
    throw new Error("unknown endpoint");
  });
  const send = (payload = refresh, authorization = "Bearer fixture-person") => handler(new Request(config.supabaseURL, {
    method: "POST", headers: {Authorization: authorization}, body: typeof payload === "string" ? payload : JSON.stringify(payload),
  }));
  return {send, providers, reservations, finishes, calls};
}

test("the exact native catalog bounds a private, fixed-output Responses request", async () => {
  const native = JSON.parse(readFileSync(new URL("../../apps/ios/WorldNiche/Resources/countries.json", import.meta.url)));
  assert.deepEqual(catalog, native.map(row => row.id).sort());
  const {send, calls, providers, reservations, finishes} = fixture();
  const response = await send({...refresh, owner: owner.toUpperCase(), version: version.toUpperCase()});
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("Cache-Control"), "no-store");
  assert.deepEqual(await response.json(), {owner, enabled: true, version, countries, expiresAt: ready.expiresAt});
  assert.equal(calls.length, 4);
  for (const call of calls) {
    assert.equal(call.redirect, "error");
    assert.ok(call.signal instanceof AbortSignal);
    assert.equal(call.method, "POST");
  }
  assert.equal(calls[0].headers.Authorization, "Bearer fixture-person");
  assert.equal(calls[0].headers.apikey, config.publicKey);
  assert.equal(calls[1].headers.apikey, config.serviceKey);
  assert.equal(calls[3].headers.apikey, config.serviceKey);
  assert.equal(calls[2].headers.Authorization, "Bearer " + config.openaiKey);
  assert.equal(calls[2].headers.apikey, undefined);
  assert.match(reservations[0].p_hash, /^[0-9a-f]{64}$/);
  assert.deepEqual(finishes[0], {...reservations[0], p_claim: claim, p_countries: countries});
  const [request] = providers;
  assert.equal(request.model, "gpt-6-luna");
  assert.equal(request.service_tier, "default");
  assert.equal(request.store, false);
  assert.equal(request.reasoning.effort, "none");
  assert.equal(request.max_output_tokens, 96);
  assert.equal(request.text.format.strict, true);
  assert.deepEqual(request.text.format.schema.properties.countries.items.enum, catalog);
  assert.deepEqual(JSON.parse(request.input), {...profile,
    eligible: catalog.filter(id => !["JP", "US", "CN"].includes(id))});
  for (const secret of [owner, version, session, claim, "fixture-", reservations[0].p_hash]) {
    assert.ok(!JSON.stringify(request).toLowerCase().includes(secret));
  }
  assert.ok(!JSON.stringify(reservations).includes("Food"));
});

test("reordering middle ranks changes the provider input, reservation and returned picks", async () => {
  const ranking = ["CN", "JP", "DE", "IT", "ES", "NZ", "US", "BR"];
  const reordered = ["CN", "JP", "DE", "ES", "IT", "NZ", "US", "BR"];
  const {send, providers, reservations} = fixture({
    // A deterministic provider lets the test isolate order without a paid call.
    recommend: input => input.ranking[3] === "IT" ? countries : [...countries].reverse(),
  });
  for (const order of [ranking, reordered]) {
    const profile = {ranking: order, visited: [...ranking].sort(), interests: [], visits: [], likes: [], passes: []};
    const response = await send({...refresh, profile});
    assert.equal(response.status, 200);
    assert.deepEqual((await response.json()).countries, order === ranking ? countries : [...countries].reverse());
    const request = providers.at(-1);
    assert.match(request.instructions, /ranking.*favorite first/);
    const input = JSON.parse(request.input);
    assert.deepEqual(input.ranking, order);
    assert.ok(order.every(id => !input.eligible.includes(id)));
    assert.deepEqual(input.visited, [...ranking].sort());
    assert.ok(!("favorites" in input || "bottom" in input));
  }
  assert.notEqual(reservations[0].p_hash, reservations[1].p_hash);
  assert.match(reservations[0].p_rank_hash, /^[a-f0-9]{64}$/);
  assert.notEqual(reservations[0].p_rank_hash, reservations[1].p_rank_hash);
});

test("only bounded provider counters can reduce a hold, never client fields or raw usage", async () => {
  const counters = {input_tokens: 1100, output_tokens: 28};
  const {send, providers, finishes} = fixture({result: {
    ...complete({countries}), usage: {...counters, other: "private"}, id: "sensitive",
  }});
  for (const key of ["usage", "p_usage", "p_rank_hash", "service_tier"]) {
    assert.equal((await send({...refresh, [key]: counters})).status, 400);
  }
  const response = await send();
  assert.equal(providers.length, 1);
  assert.deepEqual(finishes[0].p_usage, counters);
  assert.equal(JSON.stringify(finishes).includes("sensitive"), false);
  assert.deepEqual(await response.json(), {owner, enabled: true, version, countries, expiresAt: ready.expiresAt});
  for (const changes of [{input_tokens: -1}, {input_tokens: "1"}, {input_tokens: 10001},
    {output_tokens: 0}, {output_tokens: 4.5}, {output_tokens: 97}, {output_tokens: null}]) {
    const invalid = fixture({result: {...complete({countries}), usage: {...counters, ...changes}}});
    assert.equal((await invalid.send()).status, 200);
    assert.equal(invalid.finishes[0].p_usage, undefined);
  }
});

test("warnings are bounded, do not echo private data and share no quota details with clients", async () => {
  const events = [];
  const settings = {report: event => events.push(event)};
  const {send, providers} = fixture({settings, reserve: {status: "deferred", reason: "budget", retryAfter: 301}});
  for (let i = 0; i < 3; i++) {
    const response = await send();
    assert.equal(response.status, 429);
    assert.equal(response.headers.get("Retry-After"), "301");
    assert.deepEqual(await response.json(), {error: "try_later"});
  }
  assert.equal(providers.length, 0);
  const unknown = fixture({settings, reserve: {status: "deferred", reason: owner, retryAfter: "unsafe"}});
  assert.equal((await unknown.send()).headers.get("Retry-After"), "60");
  await fixture({settings, fail: true}).send();
  assert.deepEqual(events, [{event: "where_next", reason: "budget"}, {event: "where_next", reason: "request_failure"}]);
});

test("a full ranking and maximum visit detail fit the provider request cap", async () => {
  const visited = catalog.filter(id => !countries.includes(id));
  const interests = ["Food", "Music", "History", "Art", "Nature", "Beach", "Cities", "Adventure"];
  const visits = visited.slice(0, 12).map(country => ({country, styles: interests, repeated: false, rating: 5}));
  const {send, providers} = fixture();
  const response = await send({...refresh, profile: {answers: profile.answers, interests, budget: 3,
    ranking: visited, visited, visits, likes: [], passes: []}});
  assert.equal(response.status, 200);
  assert.ok(Buffer.byteLength(JSON.stringify(providers[0])) <= 8192);
});

test("travel style and rankings include all visited countries even beyond the 12 detailed summaries", async () => {
  const visited = catalog.filter(id => !countries.includes(id)).slice(0, 16);
  const visits = visited.slice(0, 12).map(country => ({country, styles: ["Music"], repeated: false}));
  const ranking = [visited[2], visited[0]];
  const passes = ["US"];
  const signals = {answers: profile.answers, interests: profile.interests, budget: 2, ranking, visits, likes: [], passes};
  const {send, providers, reservations} = fixture();
  for (const order of [visited, [...visited].reverse()]) {
    const response = await send({...refresh, profile: {...signals, visited: order}});
    assert.equal(response.status, 200);
    const input = JSON.parse(providers.at(-1).input);
    assert.deepEqual(input, {...signals, visited, eligible: catalog.filter(id => !visited.includes(id) && !passes.includes(id))});
  }
  assert.equal(reservations[0].p_hash, reservations[1].p_hash);
  const unseenInSummaries = visited.at(-1);
  const repeat = fixture({recommend: () => [...countries.slice(0, 7), unseenInSummaries]});
  assert.equal((await repeat.send({...refresh, profile: {...signals, visited}})).status, 503);
  assert.equal(repeat.finishes.length, 0);
});

test("disabled or unapproved models cannot process a profile, withdrawal still works", async () => {
  for (const settings of [{enabled: undefined}, {openaiKey: undefined}, {model: "unapproved"}, {serviceKey: undefined}]) {
    const {send, calls} = fixture({settings, state: {...enabled, enabled: false}});
    assert.equal((await send()).status, 503);
    assert.equal((await send({action: "enable", owner, version})).status, 503);
    assert.equal(calls.length, 0);
    assert.equal((await send({action: "disable", owner})).status, 200);
    assert.equal(calls.length, 1);
  }
});

test("invalid requests, extra fields and untrusted travel data never reach provider or cache", async () => {
  const {send, providers, reservations} = fixture();
  assert.equal((await send(refresh, "")).status, 401);
  for (const bad of ["{", "x".repeat(8200), {...refresh, action: "delete"}, {...refresh, version: null},
    {...refresh, action: "status"}, {...refresh, model: "x"}, {...refresh, input: "extra"}]) {
    assert.equal((await send(bad)).status, 400);
  }
  const visit = profile.visits[0];
  for (const changes of [
    {answers: undefined, budget: undefined, interests: [], visits: [], likes: [], passes: []},
    {notes: "private"}, {answers: ["linger"]}, {answers: ["quiet", "quiet", "quiet", "quiet"]},
    {interests: ["Free text"]}, {likes: ["ZZ"]}, {likes: ["US"]}, {passes: ["FR", "FR"]},
    {ranking: ["JP", "CN"]},
    ...[["JP", "JP"], ["CA"], ["private"], "JP", null].map(ranking => ({favorites: undefined, bottom: undefined, ranking})),
    {bottom: ["CA"]}, {favorites: ["CN"]}, {budget: null}, {budget: 4},
    ...[{repeated: 1}, {city: "private"}, {country: "US"}, {styles: ["private"]}, {rating: 2.3}]
      .map(extra => ({visits: [{...visit, ...extra}]})),
    {visits: [visit, visit]}, {visits: Array(13).fill(visit)}, {likes: catalog.slice(0, 13)},
  ]) {
    assert.equal((await send({...refresh, profile: {...profile, ...changes}})).status, 400);
  }
  assert.equal((await send({...refresh, profile: {...profile, visited: catalog}})).status, 422);
  assert.equal(reservations.length + providers.length, 0);
});

test("different tastes change the digest but field order does not, including zero visits", async () => {
  const {send, reservations, providers} = fixture({reserve: ready});
  const base = {...profile, visited: [], visits: [], favorites: [], bottom: []};
  for (const changes of [{}, {interests: ["History", "Food"]}, {answers: ["roam", "wander", "social", "wild"]}, {likes: []}]) {
    assert.equal((await send({...refresh, profile: {...base, ...changes}})).status, 200);
  }
  assert.equal(reservations[0].p_hash, reservations[1].p_hash);
  assert.equal(new Set(reservations.map(r => r.p_hash)).size, 3);
  assert.equal(providers.length, 0);
});

test("failed auth, stale consent, invalid caches and unavailable budgets fail closed", async () => {
  for (const [options, status] of [
    [{state: json({code: "28000"}, 400)}, 401], [{state: json({code: "42501"}, 403)}, 403],
    [{state: {...enabled, owner: crypto.randomUUID()}}, 503], [{state: {...enabled, enabled: false}}, 409],
    [{state: {...enabled, version: crypto.randomUUID()}}, 409], [{state: {...enabled, session: null}}, 503],
    [{reserve: {status: "reserved"}}, 503], [{reserve: {status: "deferred"}}, 429], [{reserve: {status: "stale"}}, 409],
    [{reserve: {status: "reserved", claim, allowed: false}}, 503],
    [{reserve: json({status: "reserved", claim}, 500)}, 503], [{reserve: {...ready, expiresAt: 10}}, 503],
    [{reserve: {...ready, countries: ["US"]}}, 503], [{reserve: {...ready, expiresAt: 99999999999}}, 503],
  ]) {
    const {send, providers} = fixture(options);
    assert.equal((await send()).status, status);
    assert.equal(providers.length, 0);
  }
});

test("refusals, incomplete results, excluded IDs, duplicates and extra output cannot enter cache", async () => {
  const ok = complete({countries});
  for (const result of [
    {status: "incomplete", output: ok.output}, {...ok, error: "private"}, {...ok, output: ok.output.concat(ok.output)},
    {...ok, output: [message("broken")]}, {...ok, output: [{...ok.output[0], content: [{type: "refusal"}]}]},
    complete({countries, reason: "invented"}), complete({countries: countries.slice(0, 1)}), complete({countries: [...countries, "IT"]}),
    ...["ZZ", "US", "JP", "FR"].map(id => complete({countries: [...countries.slice(0, 7), id]})),
    json({private: "text"}, 429), new Response("x".repeat(32769)),
  ]) {
    const {send, finishes, providers} = fixture({result});
    const response = await send();
    assert.equal(response.status, 503);
    assert.equal(providers.length, 1);
    assert.equal(finishes.length, 0);
    assert.deepEqual(await response.json(), {error: "unavailable"});
  }
  assert.equal((await fixture({fail: true}).send()).status, 503);
  assert.equal((await fixture({finish: {status: "stale"}}).send()).status, 409);
});

test("shared discovery sends only public inputs and rejects overlapping or incomplete lists", async () => {
  const lists = await discoveryEdition(async body => {
    const input = JSON.parse(body.input);
    assert.deepEqual(Object.keys(input).sort(), ["eligible", "theme"]);
    assert.equal(body.store, false);
    assert.equal(body.model, "gpt-6-luna");
    return complete({countries: input.eligible.slice(0, 8)});
  });
  assert.equal(lists.length, 6);
  assert.deepEqual(lists.flat(), catalog.slice(0, 48));
  await assert.rejects(discoveryEdition(async () => complete({countries})), /Invalid discovery/);
  await assert.rejects(discoveryEdition(async () => complete({countries: ["FR"]})), /Invalid discovery/);
});
