// Offline checks for this event. The listing suite only reads marketing/app-store.
import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";

const read = file => readFile(new URL(file, import.meta.url));
const json = async file => JSON.parse(await read(file));
const metadata = "../../../metadata/events/2.0/";
const event = await json(metadata + "event.json");
const copy = await json(metadata + event.primaryLocale + ".json");

assert.equal(event.badge, "MAJOR_UPDATE");
assert.equal(event.deepLink, "worldniche-event://passport");

for (const [field, text, max] of [
  ["referenceName", event.referenceName, 64],
  ["name", copy.name, 30],
  ["shortDescription", copy.shortDescription, 50],
  ["longDescription", copy.longDescription, 120],
]) {
  assert.ok(text?.trim() && text === text.trim() && text.length <= max, field);
  console.log(`${field} ${text.length}/${max}`);
}

const { assets } = await json("manifest.json");
assert.deepEqual(assets.map(a => a.placement), ["Event Card", "Event Details Page"]);
for (const [i, asset] of assets.entries()) {
  const data = await read(asset.file);
  assert.equal(createHash("sha256").update(data).digest("hex"), asset.sha256, asset.file);
  assert.ok(data.length <= 500_000_000);
  assert.equal(data.toString("hex", 0, 8), "89504e470d0a1a0a");
  assert.equal(data.toString("ascii", 12, 16), "IHDR");
  const w = data.readUInt32BE(16), h = data.readUInt32BE(20);
  assert.deepEqual([w, h], [asset.width, asset.height]);
  const [long, short] = i ? [h, w] : [w, h];
  assert.ok(long * 9 === short * 16 && long >= 1920 && long <= 3840);
  assert.deepEqual([data[24], data[25]], [8, 2], "Expected 8-bit RGB");
  console.log(`${asset.file} ${w} × ${h}, ${data.length} bytes, SHA-256 verified`);
}
