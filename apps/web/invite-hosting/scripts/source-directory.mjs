import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { catalogFile, validateCatalog } from "./fact-catalog.mjs";

const escapeHTML = value => value.replaceAll("&", "&amp;").replaceAll("<", "&lt;")
  .replaceAll(">", "&gt;").replaceAll('"', "&quot;");

function entry(title, publisher, href) {
  const url = new URL(href);
  assert.equal(url.protocol, "https:");
  assert.ok(!url.username && !url.password);
  return '<li><a href="' + escapeHTML(url.href) + '">' + escapeHTML(title) +
    '</a><small>' + escapeHTML(publisher) + '</small></li>';
}

export async function sourceDirectory() {
  const countries = JSON.parse(await readFile(new URL("../../../ios/WorldNiche/Resources/countries.json", import.meta.url)));
  const catalog = validateCatalog(await readFile(catalogFile), new Set(countries.map(country => country.id)));
  return countries.sort((a, b) => a.name.localeCompare(b.name, "en")).map(country => {
    const { id, name, introduction, unPopulationLocation } = country;
    assert.match(id, /^[A-Z]{2}$/);
    assert.ok(Number.isSafeInteger(unPopulationLocation));
    const population = "https://data.un.org/Data.aspx?d=PopDiv&f=variableID%3A12%3BcrID%3A" +
      unPopulationLocation + "%3BvarID%3A2%3BtimeID%3A76";
    const links = [
      entry("Country overview", introduction.sourceName, introduction.sourceURL),
      entry("Population in 2025", "United Nations · Medium projection", population),
      ...catalog.countries[id].map(fact => entry(fact.title, fact.sourceName, fact.sourceURL)),
    ];
    return '<details id="' + id + '"><summary>' + escapeHTML(name) + '</summary><ul>' +
      links.join("") + '</ul></details>';
  }).join("\n");
}
