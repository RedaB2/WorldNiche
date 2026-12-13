import { readFile } from "node:fs/promises";

// Prepare small vector plates once, from the same Natural Earth data as iOS.
// The runtime gets no editorial content, input files or alternate country list.
const resource = async name => JSON.parse(await readFile(new URL("../../../../apps/ios/WorldNiche/Resources/" + name, import.meta.url)));
const project = ([lon, lat]) => [180 + lon * (.78 + .22 * Math.cos(lat * Math.PI / 95)), 86 - lat];

function path(points, closed = true) {
  const vertices = [];
  let previous;
  for (const point of points) {
    if (!previous || Math.hypot(point[0] - previous[0], point[1] - previous[1]) >= .45) {
      vertices.push(point.map(n => Number(n.toFixed(1))).join(","));
      previous = point;
    }
  }
  return vertices.length > 2 ? "M" + vertices.join(" ") + (closed ? "Z" : "") : "";
}

function graticule() {
  let lines = "";
  for (let lon = -180; lon <= 180; lon += 30) {
    lines += path(Array.from({ length: 74 }, (_, step) => project([lon, -60 + 2 * step])), false);
  }
  for (let lat = -60; lat <= 85; lat += 29) {
    lines += path([-180, 0, 180].map(lon => project([lon, lat])), false);
  }
  return lines;
}

function bounds(ring) {
  const xs = ring.map(p => p[0]), ys = ring.map(p => p[1]);
  const width = Math.max(...xs) - Math.min(...xs), height = Math.max(...ys) - Math.min(...ys);
  return { width, height, cx: Math.min(...xs) + width / 2, cy: Math.min(...ys) + height / 2 };
}

// Center on the country's longitude for islands crossing the date line.
// Keep the local island group while excluding distant overseas territories.
function stamp(lands, country) {
  const correction = Math.cos(country.latitude * Math.PI / 180);
  const shapes = lands.map(([points]) => {
    const ring = points.map(([x, y]) => [((x - country.longitude + 540) % 360 - 180) * correction, y]);
    return { ring, ...bounds(ring) };
  });
  const main = shapes.sort((a, b) => b.width * b.height - a.width * a.height)[0];
  const reach = Math.max(main.width, main.height) * 1.2;
  const nearby = shapes.filter(s => Math.abs(s.cx - main.cx) <= (main.width + s.width) / 2 + reach
    && Math.abs(s.cy - main.cy) <= (main.height + s.height) / 2 + reach);
  const { cx, cy, width, height } = bounds(nearby.flatMap(s => s.ring));
  const scale = Math.min(66 / width, 57 / height);
  const d = nearby.map(({ ring }) => path(ring.map(([x, y]) => [(x - cx) * scale, 4 - (y - cy) * scale]))).join("");
  if (!d || !Number.isFinite(scale)) throw new Error("Missing stamp geography for " + country.id);
  return d;
}

export async function buildAtlas() {
  const atlas = { countries: {}, lands: [], grid: graticule() };
  const shapes = new Map();
  for (const { geometry, properties: { iso } } of (await resource("GlobeCountries.geojson")).features) {
    const polygons = geometry.type === "Polygon" ? [geometry.coordinates] : geometry.coordinates;
    if (!shapes.has(iso)) shapes.set(iso, []);
    shapes.get(iso).push(...polygons);
    const d = polygons.flat().map(ring => path(ring.map(project))).join("");
    if (d && iso !== "AQ") atlas.lands.push({ iso, d });
  }
  for (const country of await resource("countries.json")) {
    const { id, name, longitude, latitude } = country;
    atlas.countries[id] = { name, pin: project([longitude, latitude]), stamp: stamp(shapes.get(id), country) };
  }
  return atlas;
}
