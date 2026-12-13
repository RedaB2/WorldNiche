import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import { createServer } from "node:http";
import { inflateSync } from "node:zlib";
import { resolve, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import worker, { payload } from "../dist/server/index.js";
import { catalogFile, endpoint } from "./fact-catalog.mjs";
import { appRoutes } from "./configuration.mjs";

const webRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const output = resolve(webRoot, ".vercel/output");
const config = JSON.parse(await readFile(resolve(output, "config.json")));
assert.equal(config.version, 3);
const catalogRoute = config.routes.find(item => new RegExp(item.src).test(endpoint));
assert.equal(catalogRoute.dest, endpoint);
assert.deepEqual(catalogRoute.methods, ["GET", "HEAD"]);
assert.equal(catalogRoute.headers["content-type"], "application/json");
assert.match(catalogRoute.headers["cache-control"], /must-revalidate/);
assert.deepEqual(await readFile(resolve(output, "static", endpoint.slice(1))), await readFile(catalogFile));
const paths = [...Object.keys(payload.routes).filter(path => path !== "/invite-template"),
  "/index.html", "/.well-known/apple-app-site-association", "/apple-app-site-association"];
for (const path of paths) {
  const route = config.routes.find(item => new RegExp(item.src).test(path));
  assert.ok(route.dest.startsWith("/_assets/"), `CDN route missing: ${path}`);
  const bytes = await readFile(resolve(output, "static", route.dest.slice(1)));
  const original = await worker.fetch(new Request(`https://worldniche.app${path}`));
  assert.equal(original.status, 200, path);
  assert.deepEqual(bytes, Buffer.from(await original.arrayBuffer()), path);
  for (const key of ["content-type", "cache-control", "content-security-policy", "referrer-policy", "x-content-type-options", "permissions-policy"]) {
    assert.equal(route.headers[key], original.headers.get(key), `${path}: ${key}`);
  }
}
const aasaRoute = config.routes.find(item => new RegExp(item.src).test("/.well-known/apple-app-site-association"));
const aasa = JSON.parse(await readFile(resolve(output, "static", aasaRoute.dest.slice(1))));
const production = JSON.parse(await readFile(resolve(webRoot, "../../ops/production.json")));
assert.deepEqual(aasa.applinks.details[0].appIDs, [`${production.apple.teamID}.${production.apple.bundleID}`]);
assert.deepEqual(aasa.applinks.details[0].components, appRoutes());

function checkImage(bytes, width, height) {
  assert.ok(bytes.length < 2_000_000);
  assert.equal(bytes.subarray(0, 8).toString("hex"), "89504e470d0a1a0a");
  assert.equal(bytes.readUInt32BE(16), width);
  assert.equal(bytes.readUInt32BE(20), height);
  assert.deepEqual([...bytes.subarray(24, 29)], [8, 6, 0, 0, 0]); // Non-interlaced RGBA
  const chunks = [];
  for (let offset = 8; offset < bytes.length;) {
    const size = bytes.readUInt32BE(offset);
    const type = bytes.toString("ascii", offset + 4, offset + 8);
    assert.ok(["IHDR", "IDAT", "IEND"].includes(type), "Unexpected PNG metadata");
    if (type === "IDAT") chunks.push(bytes.subarray(offset + 8, offset + 8 + size));
    offset += size + 12;
  }
  const pixels = inflateSync(Buffer.concat(chunks));
  assert.equal(pixels.length, height * (4 * width + 1));
  assert.ok(new Set(pixels.subarray(0, 200000)).size > 64, "Empty artwork");
}

// Exercise the packaged runtime with synthetic metadata, never a hosted account.
const originalFetch = globalThis.fetch;
const previousServiceURL = process.env.WORLDNICHE_INVITE_SERVICE_URL;
const previousPublicKey = process.env.WORLDNICHE_INVITE_PUBLIC_KEY;
const previousEnvironment = process.env.VERCEL_ENV;
process.env.VERCEL_ENV = "production";
process.env.WORLDNICHE_INVITE_SERVICE_URL = "https://social.example.test";
process.env.WORLDNICHE_INVITE_PUBLIC_KEY = "sb_publishable_synthetic_key_for_tests_only";
let previewName;
let snapshot = null;
let lookupCount = 0;
globalThis.fetch = async (input, options) => {
  if (String(input) === "https://social.example.test/rest/v1/rpc/invitation_link_metadata") {
    lookupCount++;
    assert.equal(JSON.parse(options.body).p_token, "a".repeat(64));
    return Response.json(previewName ? { display_name: previewName } : {});
  }
  if (String(input) === "https://social.example.test/rest/v1/rpc/passport_link_preview") {
    assert.deepEqual(JSON.parse(options.body), { p_token: "b".repeat(64) });
    return Response.json(snapshot);
  }
  assert.equal(new URL(input).hostname, "127.0.0.1");
  return originalFetch(input, options);
};
const { default: adapter } = await import(pathToFileURL(resolve(output, "functions/fallback.func/index.cjs")));
const server = createServer(adapter);
await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
try {
  const base = `http://127.0.0.1:${server.address().port}`;
  const token = "a".repeat(64);
  for (const [path, method] of [
    [`/invite/${token}`, "GET"], [`/invite/${token}`, "HEAD"], [`/invite/${token}`, "POST"],
    [`/invite/${token}?extra=1`, "GET"], ["/invite/short", "GET"], ["/invite-template", "GET"],
    [`/invite/${token.toUpperCase()}`, "GET"], ["/_assets/not-public", "GET"], ["/missing", "GET"],
  ]) {
    const actual = await fetch(`${base}${path}`, { method });
    const expected = await worker.fetch(new Request(`https://worldniche.app${path}`, { method }));
    assert.equal(actual.status, expected.status, `${method} ${path}`);
    for (const key of ["content-type", "cache-control", "allow", "content-security-policy", "referrer-policy"]) {
      assert.equal(actual.headers.get(key), expected.headers.get(key), `${method} ${path}: ${key}`);
    }
    assert.deepEqual(Buffer.from(await actual.arrayBuffer()), Buffer.from(await expected.arrayBuffer()), path);
  }
  assert.equal(lookupCount, 2, "Only canonical GET/HEAD requests look up invitation metadata");
  previewName = "Mira";
  const personal = await fetch(`${base}/invite/${token}`);
  const html = await personal.text();
  assert.match(html, /<meta property="og:title" content="Share cultures with Mira">/);
  assert.ok(html.includes(`href="https://apps.apple.com/app/id${production.apple.appID}"`));
  assert.ok(!html.includes(token), "The invitation token must stay out of the rendered HTML");
  assert.equal(personal.headers.get("cache-control"), "no-store");
  assert.equal(personal.headers.get("etag"), null);

  // Follow the sender's URL and its image metadata as a client without an app,
  // cookies or JavaScript. Never issue a request to the production origin.
  const id = "b".repeat(64);
  const page = "/p/" + id, data = "/p-data/" + id, print = "/p-card/" + id + ".png", og = "/p-og/" + id + ".png";
  const get = async (path, status = 200, method = "GET") => {
    assert.equal(config.routes.find(route => new RegExp(route.src).test(path)).dest, "/fallback");
    const response = await fetch(base + path, { method, redirect: "error" });
    assert.equal(response.status, status);
    assert.equal(response.headers.get("cache-control"), "private, no-store");
    assert.equal(response.headers.get("referrer-policy"), "no-referrer");
    assert.match(response.headers.get("x-robots-tag"), /noindex/);
    assert.equal(response.headers.get("etag"), null);
    assert.equal(response.headers.get("set-cookie"), null);
    return response;
  };
  const images = new Set();
  for (const [design, palette, format, height] of [
    ["atlas", "pine", "portrait", 1350], ["stamps", "paper", "story", 1920], ["poster", "dusk", "square", 1080],
  ]) {
    snapshot = { countries: ["JP", "NZ"], design, palette, format };
    const source = await (await get(page)).text();
    assert.ok(Buffer.byteLength(source) < 1_000_000);
    assert.match(source, /property="og:description" content="Japan, New Zealand"/);
    assert.equal(source.includes("apple-itunes-app"), process.env.WORLDNICHE_PASSPORT_APP_LINKS === "1");
    assert.doesNotMatch(source, /<script|invitation|service_role|Mira/);
    assert.deepEqual(await (await get(data)).json(), snapshot);
    const previewURL = new URL(source.match(/property="og:image" content="([^"]+)"/)[1]);
    assert.equal(previewURL.href, production.website.url + og);
    assert.ok(source.includes('src="' + print + '"'));
    for (const [path, w, h] of [[previewURL.pathname, 1200, 630], [print, 1080, height]]) {
      const response = await get(path);
      assert.equal(response.headers.get("content-type"), "image/png");
      const bytes = Buffer.from(await response.arrayBuffer());
      checkImage(bytes, w, h);
      images.add(createHash("sha256").update(bytes).digest("hex"));
    }
  }
  assert.equal(images.size, 6);
  const head = await get(og, 200, "HEAD");
  assert.equal(head.headers.get("content-type"), "image/png");
  assert.equal((await head.arrayBuffer()).byteLength, 0);
  snapshot = null;
  for (const path of [page, data, print, og]) {
    const revoked = await get(path, 404);
    assert.doesNotMatch(await revoked.text(), /og:image|Japan|New Zealand|PNG/);
  }
} finally {
  await new Promise(resolve => server.close(resolve));
  globalThis.fetch = originalFetch;
  if (previousServiceURL === undefined) delete process.env.WORLDNICHE_INVITE_SERVICE_URL;
  else process.env.WORLDNICHE_INVITE_SERVICE_URL = previousServiceURL;
  if (previousPublicKey === undefined) delete process.env.WORLDNICHE_INVITE_PUBLIC_KEY;
  else process.env.WORLDNICHE_INVITE_PUBLIC_KEY = previousPublicKey;
  if (previousEnvironment === undefined) delete process.env.VERCEL_ENV;
  else process.env.VERCEL_ENV = previousEnvironment;
}
console.log(`PASS: country facts, ${paths.length} routes, AASA, invitation responses and Passport unfurls, images and revocation.`);
