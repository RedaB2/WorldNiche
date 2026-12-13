import test from "node:test";
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { appRoutes } from "../scripts/configuration.mjs";
import { buildAtlas } from "../scripts/passport-map.mjs";
import { createPassportLookup } from "../worker/invitation-preview.mjs";
import { createPassportHandler } from "../worker/passport.mjs";

const token = "a7".repeat(32);
const card = { design: "stamps", palette: "clay", format: "portrait", countries: ["JP", "NZ"] };
const appID = "123456789";
const catalog = { JP: "Japan", NZ: "New Zealand", US: "United States" };
const request = (path, options) => new Request("https://untrusted.example.test" + path, options);
const handler = (lookup, appLinks = false) => createPassportHandler({ lookup, catalog, appID, appLinks });

function privateResponse(res, status) {
  assert.equal(res.status, status);
  for (const header of ["cache-control", "cdn-cache-control", "vercel-cdn-cache-control"]) {
    assert.match(res.headers.get(header), /no-store/);
  }
  assert.equal(res.headers.get("referrer-policy"), "no-referrer");
  assert.match(res.headers.get("x-robots-tag"), /noindex, nofollow, noarchive, noimageindex/);
  assert.match(res.headers.get("content-security-policy"), /default-src 'none'/);
  assert.match(res.headers.get("content-security-policy"), /frame-ancestors 'none'/);
  for (const absent of ["location", "set-cookie", "etag", "last-modified", "access-control-allow-origin"]) {
    assert.equal(res.headers.get(absent), null);
  }
}

test("only a production runtime with a public key can call the read-only Passport RPC", async () => {
  const config = { serviceURL: "https://social.example.test", publicAPIKey: "sb_publishable_synthetic_key_for_tests_only" };
  let calls = 0;
  const fetcher = async (url, options) => {
    calls++;
    assert.equal(String(url), "https://social.example.test/rest/v1/rpc/passport_link_preview");
    assert.equal(options.method, "POST");
    assert.deepEqual(JSON.parse(options.body), { p_token: token });
    assert.deepEqual(options.headers, { apikey: config.publicAPIKey, "content-type": "application/json" });
    assert.ok(options.signal instanceof AbortSignal);
    assert.equal(options.redirect, "error");
    assert.equal(options.cache, "no-store");
    return Response.json(card);
  };
  for (const env of ["preview", "development", undefined]) {
    await assert.rejects(createPassportLookup(config, env, fetcher)(token));
  }
  for (const override of [{ publicAPIKey: "" }, { publicAPIKey: "service_role" }, { serviceURL: "http://test.invalid" }]) {
    await assert.rejects(createPassportLookup({ ...config, ...override }, "production", fetcher)(token));
  }
  assert.equal(calls, 0);
  const lookup = createPassportLookup(config, "production", fetcher);
  assert.deepEqual(await lookup(token), card);
  assert.equal(await lookup("invalid"), null);
  assert.equal(calls, 1);
});

test("AASA and Smart App Banner share one rollout gate, separate from invitations and the web page", async () => {
  for (const appLinks of [false, true]) {
    const paths = appRoutes(appLinks).map(item => item["/"]);
    assert.deepEqual(paths, appLinks ? ["/invite/*", "/p/" + "?".repeat(64)] : ["/invite/*"]);
    const show = handler(async value => { assert.equal(value, token); return card; }, appLinks);
    const res = await show(request("/p/" + token, { headers: { "x-forwarded-host": "bad.example.test" } }));
    privateResponse(res, 200);
    const html = await res.text();
    const css = html.match(/<style>([\s\S]+)<\/style>/)[1];
    assert.ok(res.headers.get("content-security-policy").includes(createHash("sha256").update(css).digest("base64")));
    assert.equal(html.includes("apple-itunes-app"), appLinks);
    if (appLinks) assert.ok(html.includes("app-id=" + appID + ", app-argument=https://worldniche.app/p/" + token));
    assert.match(html, /property="og:title" content="Stamp book · 2 countries"/);
    assert.match(html, /property="og:description" content="Japan, New Zealand"/);
    assert.ok(html.includes('property="og:image" content="https://worldniche.app/p-og/' + token + '.png"'));
    assert.ok(html.includes('href="https://apps.apple.com/app/id' + appID + '" rel="noreferrer"'));
    assert.doesNotMatch(html, /<script|worldniche:|example\.test|United States|<iframe|refresh/i);
    assert.equal(await (await show(request("/p/" + token, { headers: { "user-agent": "bot" } }))).text(), html);
    const data = await show(request("/p-data/" + token));
    privateResponse(data, 200);
    assert.deepEqual(await data.json(), card);
  }
});

test("malformed capabilities, query strings and unsupported methods make no RPC", async () => {
  let calls = 0;
  const show = handler(async () => { calls++; return card; });
  for (const path of ["/p", "/p/", "/p/short", "/p/" + token + "/", "/p/" + token.toUpperCase(),
    "/p/%61" + token.slice(1), "/p/" + token + "?foo=1", "/p-data/" + token + ".png", "/p-card/" + token,
    "/p-og/" + token + ".png?foo=1"]) {
    const response = await show(request(path));
    privateResponse(response, 404);
    assert.ok(!(await response.text()).includes(token));
  }
  for (const method of ["POST", "OPTIONS", "DELETE", "PUT"]) {
    const response = await show(request("/p/" + token, { method }));
    privateResponse(response, 405);
    assert.equal(response.headers.get("allow"), "GET, HEAD");
  }
  for (const path of ["/invite/" + token, "/privacy", "/support", "/delete-account", "/"]) {
    assert.equal(await show(request(path)), null);
  }
  assert.equal(calls, 0);
});

test("expired, revoked, unavailable and invalid results never expose a prior card, metadata or service details", async () => {
  let value = card;
  const show = handler(async () => value, true);
  const req = request("/p/" + token, { headers: { "accept-language": "en;q=0.1,fr-CA;q=0.9" } });
  privateResponse(await show(req), 200);
  value = null;
  const expired = await show(req);
  privateResponse(expired, 404);
  assert.equal(expired.headers.get("content-language"), "fr");
  assert.match(await expired.text(), /Passeport indisponible/);
  for (const path of ["/p-card/" + token + ".png", "/p-og/" + token + ".png", "/p-data/" + token]) {
    const response = await show(request(path, { headers: { "if-none-match": "*", range: "bytes=0-1" } }));
    privateResponse(response, 404);
    assert.equal(await response.text(), path.includes("data") ? "null" : "");
  }
  for (const invalid of [{ owner_id: "private" }, { countries: ["JP", "JP"] }, { countries: ["NZ", "JP"] },
    { countries: ["XX"] }, { countries: [] }, { countries: Array(13).fill("JP") },
    { countries: [["JP"]] }, { countries: ["<script>"] }, { format: ["story"] }, { palette: "toString" }, { design: "private" }]) {
    value = { ...card, ...invalid };
    const response = await show(req);
    privateResponse(response, 503);
    assert.doesNotMatch(await response.text(), /private|Japan|og:image|apple-itunes-app|<script|owner_id/);
    assert.equal(await (await show(request("/p-data/" + token))).text(), "null");
  }
  const offline = handler(async () => { throw new Error(token); });
  const response = await offline(request("/p/" + token, { headers: { "accept-language": "es" } }));
  privateResponse(response, 503);
  const text = await response.text();
  assert.match(text, /Vuelve a intentarlo/);
  assert.ok(!text.includes(token));
});

test("every bundled country gets an on-map pin and stamp, including island groups and the date line", async () => {
  const { countries } = await buildAtlas();
  assert.equal(Object.keys(countries).length, 195);
  for (const country of Object.values(countries)) {
    assert.match(country.stamp, /^M[-\d., MZ]+Z$/);
    assert.ok(country.pin.every(Number.isFinite));
  }
  for (const code of ["JP", "NZ", "FJ"]) assert.ok(countries[code].stamp.split("M").length > 2, code);
});
