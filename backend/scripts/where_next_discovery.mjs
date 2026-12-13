// Operator-only refresh of the bundled, non-personalized Where next edition.
// Keep these six calls out of app launches and CI.
import {rename, writeFile} from "node:fs/promises";
import {catalog, providerBody, selection} from "../supabase/functions/where-next/shortlist.ts";

const themes = [
  "Ports, islands and river towns", "Craft and music traditions", "Architecture and old streets",
  "Mountains and quiet landscapes", "Food and public markets", "Archaeology and ancient routes",
];

export async function discoveryEdition(request) {
  const lists = [];
  for (const theme of themes) {
    const used = new Set(lists.flat());
    const eligible = catalog.filter(id => !used.has(id));
    const input = {eligible, theme};
    const body = providerBody("gpt-6-luna", input);
    body.instructions = "Choose eight different countries from eligible for a globe discovery collection. " +
      "Order by fit for the theme, vary regions, and mix familiar places with unexpected ones. " +
      "Use cultural and geographical connections. Return only country codes. No travel advice.";
    const picks = selection(await request(body), input);
    if (!picks) throw new Error("Invalid discovery selection");
    lists.push(picks);
  }
  return lists;
}

if (import.meta.main) {
  const key = process.env.WHERE_NEXT_OPENAI_KEY;
  if (!key || process.argv[2] !== "--refresh") throw new Error("Requires a dedicated key and --refresh");
  const target = new URL("../../apps/ios/WorldNiche/Resources/where-next-discovery.json", import.meta.url);
  const temp = new URL(target.href + ".tmp");
  try {
    const lists = await discoveryEdition(async body => {
      const result = await fetch("https://api.openai.com/v1/responses", {
        method: "POST", headers: {Authorization: "Bearer " + key, "Content-Type": "application/json"},
        body: JSON.stringify(body), redirect: "error", signal: AbortSignal.timeout(20000),
      });
      if (!result.ok) {
        console.error("Provider HTTP status", result.status);
        throw new Error();
      }
      return result.json();
    });
    await writeFile(temp, "[\n  " + lists.map(row => JSON.stringify(row)).join(",\n  ") + "\n]\n", {flag: "wx"});
    await rename(temp, target);
    console.log("Validated six discovery lists with 48 distinct catalog countries.");
  } catch {
    console.error("Discovery refresh failed. Existing edition preserved.");
    process.exitCode = 1;
  }
}
