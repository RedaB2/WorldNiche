import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { sourceDirectory } from "../scripts/source-directory.mjs";
import { catalogFile } from "../scripts/fact-catalog.mjs";

test("country directory credits the overview, population and every current story", async () => {
  const html = await sourceDirectory();
  const catalog = JSON.parse(await readFile(catalogFile));
  const entries = new Map(Array.from(html.matchAll(/<details id="([A-Z]{2})">(.+?)<\/details>/g),
    match => [match[1], match[2]]));
  assert.equal(entries.size, 195);
  for (const [code, facts] of Object.entries(catalog.countries)) {
    const entry = entries.get(code);
    assert.match(entry, /Country overview/);
    assert.match(entry, /https:\/\/data\.un\.org\/Data\.aspx\?d=PopDiv&amp;f=/);
    assert.equal(entry.match(/<li>/g).length, 2 + facts.length);
    for (const fact of facts) assert.ok(entry.includes(new URL(fact.sourceURL).href.replaceAll("&", "&amp;")), fact.id);
  }
});
