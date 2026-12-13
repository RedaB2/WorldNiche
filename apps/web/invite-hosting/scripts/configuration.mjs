import { readFile } from "node:fs/promises";
import { resolve } from "node:path";

// Older apps have the same associated domain but don't understand Passport URLs.
export function appRoutes(passports = process.env.WORLDNICHE_PASSPORT_APP_LINKS === "1") {
  const components = [{ "/": "/invite/*", comment: "WorldNiche friend invitations only" }];
  if (passports) components.push({ "/": "/p/" + "?".repeat(64), comment: "Shared Passport pages only" });
  return components;
}

// Local overrides stay ignored. Delivery snapshots carry public production routing.
export async function readConfiguration(root, name) {
  for (const kind of ["local", "production", "example"]) {
    try {
      return JSON.parse(await readFile(resolve(root, `${name}.${kind}.json`), "utf8"));
    } catch (error) {
      if (error.code !== "ENOENT" || kind === "example") throw error;
    }
  }
}
