import { copyFile, readFile, writeFile, mkdir, rm } from "node:fs/promises";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { execFileSync } from "node:child_process";
import { payload, securityHeaders } from "../dist/server/index.js";
import { endpoint, readPublishedCatalog } from "./fact-catalog.mjs";
import { buildAtlas } from "./passport-map.mjs";

const webRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const catalog = await readPublishedCatalog(process.env.CATALOG_BASE_SHA, { production: process.env.VERCEL_ENV === "production" });
const output = resolve(webRoot, ".vercel/output");
await rm(output, { recursive: true, force: true });
await mkdir(resolve(output, "static/_assets"), { recursive: true });
const functionRoot = resolve(output, "functions/fallback.func");
await mkdir(functionRoot, { recursive: true });

const routing = [];
const written = new Set();
const escape = (value) => value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
const overrides = {};
async function addRoute(path, route) {
  const blob = payload.blobs[route.blob];
  const asset = `_assets/${route.blob}`;
  if (!written.has(asset)) {
    await writeFile(resolve(output, "static", asset), Buffer.from(blob.base64, "base64"));
    written.add(asset);
    overrides[asset] = { contentType: route.type };
  }
  routing.push({
    src: `^${escape(path)}$`, methods: ["GET", "HEAD"], caseSensitive: true,
    dest: `/${asset}`, headers: { ...securityHeaders, "cache-control": route.cache, "content-type": route.type },
  });
}
for (const [path, route] of Object.entries(payload.routes)) {
  if (path !== "/invite-template") await addRoute(path, route);
}
await addRoute("/index.html", payload.routes["/"]);
for (const path of ["/.well-known/apple-app-site-association", "/apple-app-site-association"]) {
  await addRoute(path, payload.association);
}

const catalogPath = resolve(output, "static", endpoint.slice(1));
await mkdir(dirname(catalogPath), { recursive: true });
await writeFile(catalogPath, catalog.bytes);
routing.push({
  src: `^${escape(endpoint)}$`, methods: ["GET", "HEAD"], caseSensitive: true, dest: endpoint,
  headers: { ...securityHeaders, "content-type": "application/json", "cache-control": "public, max-age=0, must-revalidate" },
});

const commit = process.env.VERCEL_GIT_COMMIT_SHA || process.env.GITHUB_SHA
  || execFileSync("git", ["rev-parse", "HEAD"], { cwd: webRoot, encoding: "utf8" }).trim();
if (!/^[0-9a-f]{40}$/.test(commit)) throw new Error("Missing exact Git commit for deployment provenance");
await writeFile(resolve(output, "static/deployment.json"), JSON.stringify({ repository: "RedaB2/WorldNiche", commit }) + "\n");
routing.push({ src: "^/deployment\\.json$", methods: ["GET", "HEAD"], dest: "/deployment.json", headers: {
  ...securityHeaders, "content-type": "application/json", "cache-control": "no-store",
} });
// Personal previews and errors go to the function. Public assets stay on the CDN.
routing.push({ src: "/.*", dest: "/fallback" });
await writeFile(resolve(output, "config.json"), JSON.stringify({ version: 3, routes: routing, overrides }, null, 2) + "\n");

const invitation = payload.routes["/invite-template"];
const fallback = {
  routes: { "/invite-template": invitation }, association: payload.association,
  blobs: Object.fromEntries([invitation.blob, payload.association.blob].map(key => [key, payload.blobs[key]])),
};
const handler = await readFile(new URL("../worker/handler.js", import.meta.url), "utf8");
const aasa = JSON.parse(Buffer.from(payload.blobs[payload.association.blob].base64, "base64"));
const { apple } = JSON.parse(await readFile(resolve(webRoot, "../../ops/production.json")));
const atlas = await buildAtlas();
await copyFile(resolve(webRoot, "landing-site/assets/logo.png"), resolve(functionRoot, "logo.png"));
await writeFile(resolve(functionRoot, "passport.json"), JSON.stringify({
  catalog: Object.fromEntries(Object.entries(atlas.countries).map(([id, { name }]) => [id, name])),
  appID: apple.appID, appLinks: aasa.applinks.details[0].components.some(route => route["/"].startsWith("/p/")),
}));
await writeFile(resolve(functionRoot, "atlas.json"), JSON.stringify(atlas));
await writeFile(resolve(functionRoot, "handler.mjs"), `${handler}
import { createInvitationLookup, createPassportLookup } from './invitation-preview.mjs';
import { createPassportHandler } from './passport.mjs';
import config from './passport.json' with { type: 'json' };
const service = {
  serviceURL: process.env.WORLDNICHE_INVITE_SERVICE_URL,
  publicAPIKey: process.env.WORLDNICHE_INVITE_PUBLIC_KEY,
};
export default createHandler(${JSON.stringify(fallback)}, {
  invitationName: createInvitationLookup(service),
  passport: createPassportHandler({ ...config, lookup: createPassportLookup(service, process.env.VERCEL_ENV) }),
});\n`);
for (const filename of ["invitation-preview.mjs", "passport.mjs", "passport.css", "passport-art.mjs"]) {
  await copyFile(new URL("../worker/" + filename, import.meta.url), resolve(functionRoot, filename));
}
// WASM and two licensed font faces, with no platform-specific native bindings.
for (const [target, source] of Object.entries({
  "resvg.mjs": "@resvg/resvg-wasm/index.mjs",
  "render.wasm": "@resvg/resvg-wasm/index_bg.wasm",
  "serif.ttf": "@expo-google-fonts/libre-baskerville/400Regular/LibreBaskerville_400Regular.ttf",
  "mono.ttf": "@expo-google-fonts/ibm-plex-mono/500Medium/IBMPlexMono_500Medium.ttf",
  "LICENSE_SERIF": "@expo-google-fonts/libre-baskerville/LICENSE_FONT",
  "LICENSE_MONO": "@expo-google-fonts/ibm-plex-mono/LICENSE_FONT",
})) await copyFile(resolve(webRoot, "node_modules", source), resolve(functionRoot, target));
await writeFile(resolve(functionRoot, "index.cjs"), await readFile(new URL("../worker/vercel-adapter.cjs", import.meta.url)));
await writeFile(resolve(functionRoot, ".vc-config.json"), JSON.stringify({
  runtime: "nodejs24.x", handler: "index.cjs", launcherType: "Nodejs", maxDuration: 10,
}, null, 2) + "\n");
console.log(`Prepared Vercel build: ${written.size} media and page assets, fact catalog revision ${catalog.revision}, invitation fallback, commit ${commit}.`);
