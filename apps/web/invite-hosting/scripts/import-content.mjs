import { sourceDirectory } from "./source-directory.mjs";
import { cp, readFile, writeFile, mkdir, readdir, rm } from "node:fs/promises";
import { resolve, dirname, extname } from "node:path";
import { fileURLToPath } from "node:url";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const args = process.argv.slice(2);
if (args.length !== 4 || args[0] !== "--landing" || args[2] !== "--invites") {
  throw new Error("Use: node scripts/import-content.mjs --landing ABSOLUTE_LANDING_DIR --invites ABSOLUTE_INVITE_DIR");
}
const allowed = new Set([".html", ".css", ".js", ".png", ".jpg", ".jpeg", ".webp", ".svg", ".mp4", ".woff2"]);
async function copyTree(source, target) {
  await mkdir(target, { recursive: true });
  for (const entry of await readdir(source, { withFileTypes: true })) {
    if (entry.name.startsWith(".")) continue;
    if (entry.isSymbolicLink()) throw new Error(`Source symlink is not allowed: ${entry.name}`);
    if (entry.isDirectory()) await copyTree(resolve(source, entry.name), resolve(target, entry.name));
    else if (entry.isFile() && allowed.has(extname(entry.name))) await cp(resolve(source, entry.name), resolve(target, entry.name));
  }
}
for (const [kind, source] of [["landing", args[1]], ["invite", args[3]]]) {
  const target = resolve(root, "content", kind);
  await rm(target, { recursive: true, force: true });
  await copyTree(resolve(source), target);
}

// Fill the shared invitation template for worldniche.app. Standalone exports
// supply their own install action when they import the original template.
const { apple } = JSON.parse(await readFile(new URL("../../../../ops/production.json", import.meta.url)));
if (!/^\d+$/.test(apple.appID)) throw new Error("Missing public App Store ID");
const invite = resolve(root, "content/invite/index.html");
const template = await readFile(invite, "utf8");
if (!template.includes("__INSTALL_ACTION__")) throw new Error("Missing invitation install action");
const install = `<p class="install"><a href="https://apps.apple.com/app/id${apple.appID}">Get WorldNiche on the App Store</a></p>
    <p class="install-note">After installing, return to this invitation and tap Open in WorldNiche.</p>`;
await writeFile(invite, template.replace("__INSTALL_ACTION__", install));
console.log("Imported landing and invitation sources with the public App Store link.");

const directoryPath = resolve(root, "content/landing/sources.html");
const directoryPage = await readFile(directoryPath, "utf8");
const directory = await sourceDirectory();
await writeFile(directoryPath, directoryPage.replace("<!-- COUNTRY_DIRECTORY -->", () => directory));
