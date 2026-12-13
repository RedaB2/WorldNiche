// Build the web package first. From the repo root, run the following for the
// simulator or append --test to exercise the recipient flow on a fresh port.
// sh backend/tests/run_database.sh --isolated node backend/tests/passport_local.mjs
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { randomUUID } from "node:crypto";
import { once } from "node:events";
import { readFile, stat } from "node:fs/promises";
import { createServer } from "node:http";
import { isAbsolute } from "node:path";
import { inflateSync } from "node:zlib";

const [psql, socket] = process.argv.slice(-2);
const testing = process.argv[2] === "--test";
if (process.argv.length !== (testing ? 5 : 4) || !isAbsolute(psql) ||
    !/^\/tmp\/worldniche-db-tests\.[A-Za-z0-9]+$/.test(socket) ||
    !(await stat(socket + "/.s.PGSQL.55433")).isSocket()) {
  throw new Error("Run with backend/tests/run_database.sh --isolated");
}

const owner = "11111111-1111-4111-8111-111111111111";
const session = randomUUID();
const auth = `set role authenticated; set request.jwt.claims='${JSON.stringify({ sub: owner, session_id: session })}';`;
const fail = status => Object.assign(new Error("Local Passport request failed"), { status });

function sql(statement) {
  // Never put a token in process arguments or echo a failing statement.
  const args = ["-X", "-h", socket, "-p", "55433", "-U", "wn_test", "-d", "postgres",
    "-Atq", "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=sqlstate"];
  return new Promise((resolve, reject) => {
    const db = execFile(psql, args, { env: {}, timeout: 10_000 }, (error, stdout, stderr) => {
      if (!error) return resolve(stdout.trim());
      const state = stderr.match(/\b(PT429|22023|42501|28000)\b/)?.[1];
      reject(fail(({ PT429: 429, "22023": 400, "42501": 403, "28000": 401 })[state] ?? 500));
    });
    db.stdin.end(statement + "\n");
  });
}

const changes = ["JP", "MA", "FR", "BR", "FR", "US", "NZ"].map(countryId => {
  const id = randomUUID();
  return { id, operation: randomUUID(), revision: 0,
    payload: { id, countryId, city: "Hidden city", memory: "Hidden note", styles: [], createdAt: 1 } };
});
await sql(`begin;
  insert into auth.users values ('${owner}','studio@example.invalid',now());
  insert into auth.sessions values ('${session}','${owner}');
  ${auth}
  select public.ensure_private_account();
  select public.sync_travel_visits('${owner}',0,'${JSON.stringify(changes)}');
  commit;`);

// Enable the recipient flow only inside this disposable loopback fixture.
await sql(await readFile(new URL("../supabase/enable_passport_links.sql", import.meta.url), "utf8"));

// All SQL expressions are fixed. The database checks each country against the
// owner's synced visits and validates the design, palette and format.
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
async function rpc(name, body) {
  if (!body || Array.isArray(body) || typeof body !== "object") throw fail(400);
  const fields = (...keys) => Object.keys(body).length === keys.length && keys.every(key => Object.hasOwn(body, key));
  const valid = (value, pattern) => typeof value === "string" && pattern.test(value);
  let expression, role = auth;
  switch (name) {
    case "passport_link_preview":
      if (!fields("p_token") || !valid(body.p_token, /^[0-9a-f]{64}$/)) return null;
      role = "set role anon;";
      expression = "public.passport_link_preview(b->>'p_token')";
      break;
    case "create_passport_link":
      if (!fields("p_owner", "p_countries", "p_design", "p_palette", "p_format") || !valid(body.p_owner, uuid) ||
          !Array.isArray(body.p_countries) || body.p_countries.some(code => !valid(code, /^[A-Z]{2}$/)) ||
          ![body.p_design, body.p_palette, body.p_format].every(v => valid(v, /^[a-z]{1,10}$/))) throw fail(400);
      expression = `public.create_passport_link((b->>'p_owner')::uuid, array(select jsonb_array_elements_text(b->'p_countries')),
                    b->>'p_design', b->>'p_palette', b->>'p_format')`;
      break;
    case "my_passport_links":
      if (!fields("p_owner") || !valid(body.p_owner, uuid)) throw fail(400);
      expression = "public.my_passport_links((b->>'p_owner')::uuid)";
      break;
    case "revoke_passport_link":
      if (!fields("p_owner", "p_id") || !valid(body.p_owner, uuid) || !valid(body.p_id, uuid)) throw fail(400);
      expression = "public.revoke_passport_link((b->>'p_owner')::uuid,(b->>'p_id')::uuid)";
      break;
    default: throw fail(404);
  }
  const encoded = Buffer.from(JSON.stringify(body)).toString("hex");
  const result = await sql(`${role}
    select coalesce(to_jsonb(${expression}),'null')
    from (select convert_from(decode('${encoded}','hex'),'UTF8')::jsonb as b) input;`);
  return JSON.parse(result);
}

const output = new URL("../../apps/web/.vercel/output/", import.meta.url);
const packaged = new URL("functions/fallback.func/", output);
const { createPassportHandler } = await import(new URL("passport.mjs", packaged));
const config = JSON.parse(await readFile(new URL("passport.json", packaged)));
const { routes } = JSON.parse(await readFile(new URL("config.json", output)));
let origin, preview;
const server = createServer(async (req, res) => {
  try {
    const url = new URL(req.url, origin);
    if (url.origin !== origin || req.headers.host !== url.host || req.headers.authorization ||
        (req.headers.origin && req.headers.origin !== origin)) throw fail(403);
    if (req.method === "POST" && req.url.startsWith("/rpc/")) {
      let body = "";
      for await (const part of req) {
        body += part;
        if (body.length > 1024) throw fail(413);
      }
      const data = await rpc(req.url.slice(5), JSON.parse(body));
      res.writeHead(200, { "content-type": "application/json", "cache-control": "private, no-store" });
      return res.end(JSON.stringify(data));
    }
    const result = await preview(new Request(url, { method: req.method, headers: req.headers }));
    if (result) {
      res.writeHead(result.status, Object.fromEntries(result.headers));
      return res.end(req.method === "HEAD" ? undefined : Buffer.from(await result.arrayBuffer()));
    }
    const asset = routes.find(route => new RegExp(route.src).test(url.pathname));
    if (!asset?.dest.startsWith("/_assets/") || !["GET", "HEAD"].includes(req.method)) throw fail(404);
    const bytes = req.method === "HEAD" ? undefined : await readFile(new URL("static" + asset.dest, output));
    res.writeHead(200, asset.headers);
    res.end(bytes);
  } catch (error) {
    if (!res.headersSent) res.writeHead(error.status ?? (error instanceof SyntaxError ? 400 : 503), { "cache-control": "no-store" });
    res.end();
  }
});
server.listen(testing ? 0 : 17681, "127.0.0.1");
await once(server, "listening");
origin = `http://127.0.0.1:${server.address().port}`;
preview = createPassportHandler({ ...config, origin, lookup: token => rpc("passport_link_preview", { p_token: token }) });

async function checkPNG(path, width, height) {
  const response = await get(path);
  assert.equal(response.headers.get("content-type"), "image/png");
  const png = Buffer.from(await response.arrayBuffer());
  assert.equal(png.subarray(0, 8).toString("hex"), "89504e470d0a1a0a");
  assert.equal(png.readUInt32BE(16), width);
  assert.equal(png.readUInt32BE(20), height);
  const chunks = [];
  for (let i = 8; i < png.length;) {
    const length = png.readUInt32BE(i);
    const type = png.toString("ascii", i + 4, i + 8);
    assert.ok(["IHDR", "IDAT", "IEND"].includes(type));
    if (type === "IDAT") chunks.push(png.subarray(i + 8, i + 8 + length));
    i += length + 12;
  }
  assert.equal(inflateSync(Buffer.concat(chunks)).length, height * (1 + width * 4));
}

async function get(path, status = 200, method = "GET") {
  const response = await fetch(origin + path, { method, redirect: "error" });
  assert.equal(response.status, status);
  for (const key of ["cache-control", "cdn-cache-control", "vercel-cdn-cache-control"]) {
    assert.match(response.headers.get(key), /no-store/);
  }
  assert.match(response.headers.get("x-robots-tag"), /noindex/);
  assert.equal(response.headers.get("referrer-policy"), "no-referrer");
  for (const key of ["set-cookie", "etag", "last-modified"]) assert.ok(!response.headers.has(key));
  if (method === "HEAD") assert.equal((await response.arrayBuffer()).byteLength, 0);
  return response;
}

async function checkRecipient() {
  const post = async (name, body, status = 200) => {
    const response = await fetch(origin + "/rpc/" + name, { method: "POST", body: JSON.stringify(body), redirect: "error" });
    assert.equal(response.status, status);
    return status === 200 ? response.json() : null;
  };
  const request = { p_owner: owner, p_countries: ["MA", "JP"], p_palette: "clay", p_design: "stamps", p_format: "portrait" };
  await post("create_passport_link", { ...request, memory: "Hidden note" }, 400);
  await post("create_passport_link", { ...request, p_countries: ["IT"] }, 400);
  await post("create_passport_link", { ...request, p_owner: randomUUID() }, 403);
  const { id, token } = await post("create_passport_link", request);
  const page = "/p/" + token, data = "/p-data/" + token;
  const og = "/p-og/" + token + ".png", print = "/p-card/" + token + ".png";
  await get("/p/invalid", 404);
  await get(page + "?extra=1", 404);
  const html = await (await get(page)).text();
  assert.ok(html.includes('property="og:description" content="Japan, Morocco"'));
  assert.ok(html.includes(`property="og:image" content="${origin + og}"`));
  assert.ok(html.includes(`src="${print}"`));
  assert.ok(!/<script|Hidden note|Hidden city|Brazil|France|United States|New Zealand|example\.invalid/i.test(html));
  assert.ok(!html.includes(owner) && !html.includes(session) && !html.includes(id));
  assert.deepEqual(await (await get(data)).json(), {
    countries: ["JP", "MA"], palette: "clay", design: "stamps", format: "portrait",
  });
  for (const path of [page, data, og, print]) await get(path, 200, "HEAD");
  await checkPNG(og, 1200, 630);
  await checkPNG(print, 1080, 1350);
  const links = await post("my_passport_links", { p_owner: owner });
  assert.ok(links.length === 1 && links[0].id === id && !("token" in links[0]));
  assert.equal(await post("revoke_passport_link", { p_owner: owner, p_id: id }), true);
  for (const path of [page, data, og, print]) {
    await get(path, 404, "HEAD");
    const body = await (await get(path, 404)).text();
    assert.ok(!body.includes(token) && !/Japan|Morocco|og:image/.test(body));
    if (path !== page) assert.equal(body, path === data ? "null" : "");
  }
}

if (testing) {
  try {
    await checkRecipient();
    console.log("PASS: local creation, anonymous HTML, decoded preview and print, privacy headers and revocation.");
  } catch (error) {
    // Report the test line without logging assertion payloads, database details or URLs.
    console.error("Passport integration failed at line", error.stack?.match(/passport_local\.mjs:(\d+)/)?.[1] ?? "unknown");
    process.exitCode = 1;
  } finally {
    server.close();
  }
} else {
  console.log("Synthetic Passport simulator server ready on loopback.");
}
