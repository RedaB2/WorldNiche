import { readFileSync } from "node:fs";
import { initWasm, Resvg } from "./resvg.mjs";
import atlas from "./atlas.json" with { type: "json" };

const asset = name => readFileSync(new URL(name, import.meta.url));
await initWasm(asset("render.wasm"));
const font = { fontBuffers: [asset("serif.ttf"), asset("mono.ttf")] };
const palettes = {
  pine: ["#103E36", "#FFF2D9", "#F3BF69", "#70A791"],
  paper: ["#FBF1D9", "#153F37", "#A34028", "#89AA92"],
  clay: ["#913F2D", "#FFF1D5", "#FFD482", "#DB8765"],
  dusk: ["#222F4E", "#FFF1D5", "#F4AE94", "#7794B3"],
};

function png(svg) {
  const image = new Resvg(svg, { font });
  try {
    const rendered = image.render();
    try { return rendered.asPng(); }
    finally { rendered.free(); }
  } finally { image.free(); }
}

const root = (width, height) => `<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="${width}" height="${height}"`;
const logo = Buffer.from(png(`${root(128, 118)}>
  <image width="128" height="118" xlink:href="data:image/png;base64,${asset("logo.png").toString("base64")}"/></svg>`)).toString("base64");
const repeat = (n, make) => Array.from({ length: n }, (_, i) => make(i)).join("");
const path = (d, color, width = .8, opacity = 1) => `<path d="${d}" fill="none" stroke="${color}" stroke-width="${width}" opacity="${opacity}"/>`;
const dot = (x, y, r, fill) => `<circle cx="${x}" cy="${y}" r="${r}" fill="${fill}"/>`;
const star = (x, y, r, color) => `<path transform="translate(${x} ${y}) scale(${r})" fill="${color}" d="M0 -1L.18 -.18 1 0 .18 .18 0 1 -.18 .18 -1 0 -.18 -.18Z"/>`;
const type = (text, x, y, size, color, tracking = null) =>
  `<text x="${x}" y="${y + .33 * size}" text-anchor="middle" font-family="${tracking === null ? "Libre Baskerville" : "IBM Plex Mono"}" font-size="${size}" fill="${color}" letter-spacing="${tracking ?? 0}">${String(text).replaceAll("&", "&amp;").replaceAll("<", "&lt;")}</text>`;
const rays = (count, x, y, start, length, color, opacity) => `<g transform="translate(${x} ${y})" stroke="${color}" stroke-width=".8" opacity="${opacity}">` +
  repeat(count, i => `<path transform="rotate(${360 * i / count})" d="M0 ${start}V${length(i)}"/>`) + "</g>";

function brand(x, y, ink) {
  return `<filter id="tint"><feFlood flood-color="${ink}"/><feComposite in2="SourceAlpha" operator="in"/></filter>
    <image x="${x - 83}" y="${y - 16}" width="32" height="32" xlink:href="data:image/png;base64,${logo}" filter="url(#tint)"/>` +
    type("WorldNiche", x + 16, y, 20, ink);
}

function border(w, h, ink, gold, poster) {
  const pattern = repeat(40, i => `M0 ${6 + i * 6}Q${w * .375} ${210 - i * 3} ${w} ${3 + i * 4.8}`);
  return (poster ? "" : path(pattern, ink, .6, .054) + `<g transform="translate(${w} ${h}) rotate(180)">${path(pattern, ink, .6, .054)}</g>`) +
    [12, 16].map(d => `<rect x="${d}" y="${d}" width="${w - 2 * d}" height="${h - 2 * d}" rx="${24 - d}" fill="none" stroke="${gold}" stroke-width="${d === 12 ? 1.2 : .6}" opacity=".76"/>`).join("") +
    [28, w - 28].map(x => star(x, 28, 7, gold) + star(x, h - 28, 7, gold)).join("");
}

function ornament(x, y, color) {
  return path(`M${x - 165} ${y}h63m204 0h63`, color) +
    repeat(5, i => star(x + (i - 2) * 27, y, i === 2 ? 9 : 4, color));
}

function map(codes, x, y, width, [ground, ink, gold, sage]) {
  const selected = new Set(codes);
  const lands = atlas.lands.map(({ iso, d }) =>
    `<path d="${d}" fill="${selected.has(iso) ? gold : sage}" fill-opacity="${selected.has(iso) ? 1 : .74}"/>`).join("");
  const pins = codes.map(id => dot(...atlas.countries[id].pin, 3.4, ink)).join("");
  return `<g transform="translate(${x - width / 2} ${y - width * .222}) scale(${width / 360} ${width / 348})">
    ${path(atlas.grid, sage, .48, .45)}
    <g fill-rule="evenodd" stroke="${ground}" stroke-opacity=".76" stroke-width=".4">${lands}</g>
    <g stroke="${ground}" stroke-width="1.2">${pins}</g>
    <g transform="translate(31 122)">
      <circle r="12" fill="none" stroke="${gold}" stroke-width=".75"/>
      <g transform="rotate(45)">${star(0, 0, 14, sage)}</g>
      ${star(0, 0, 18, gold) + star(0, 0, 6, ground) + type("N", 0, -25, 9, ink, 0)}
    </g>
  </g>`;
}

function stamp(id, i, ground) {
  const color = ["#9b4633", "#285b55", "#395479", "#885123", "#7b3654", "#116974"][i % 6];
  const paper = ["#FFE4BF", "#DCEDD8", "#D4E6EF", "#FEE7AC", "#F6D3C5", "#C8E6DC"][i % 6];
  const { stamp: shape, name } = atlas.countries[id];
  const split = name.split("").reduce((at, ch, j) => ch === " " && Math.abs(j - name.length / 2) < Math.abs(at - name.length / 2) ? j : at, 0);
  const label = name.length > 13 && split
    ? [name.slice(0, split), name.slice(split + 1)].map((s, i) => type(s, 0, 40 + i * 10, Math.min(9, 132 / s.length), color)).join("")
    : type(name, 0, 45, Math.min(13.5, 131 / name.length), color);
  return `<rect x="-54" y="-61" width="108" height="128" fill="#000" opacity=".16"/>
    <rect x="-54" y="-64" width="108" height="128" fill="${paper}" stroke="${ground}" stroke-linecap="round" stroke-width="5.5" stroke-dasharray=".1 6.85"/>
    <rect x="-47" y="-57" width="94" height="114" fill="none" stroke="${color}" stroke-width="1.2"/>
    <rect x="-44" y="-54" width="88" height="23" fill="${color}"/>
    ${type(id, 0, -43, 15, paper, 3)}
    ${rays(36, 0, 4, 12, () => 31, color, .35)}
    <path d="${shape}" fill="${color}"/>
    ${label}`;
}

function stamps(codes, x, y, w, h, ground) {
  const n = codes.length;
  const cols = n <= 2 ? n : n <= 4 ? 2 : n <= 9 ? 3 : 4;
  const rows = Math.ceil(n / cols);
  const unit = Math.min(w / cols, h / (rows * 1.14), 246);
  return repeat(n, i => {
    const row = Math.floor(i / cols);
    const cx = x + (i % cols - (Math.min(n - row * cols, cols) - 1) / 2) * unit;
    const cy = y + (row - (rows - 1) / 2) * unit * 1.14;
    return `<g transform="translate(${cx} ${cy}) rotate(${[-4.4, 2, -1.6, 3.1, -2.7, 4.8][i % 6]}) scale(${unit / 129})">${stamp(codes[i], i, ground)}</g>`;
  });
}

function landscape(w, h, palette, ink, gold) {
  const wide = w > h;
  const x = wide ? 560 : 305, y = h * .67;
  const ridges = [
    [62,58,64,66,61.5,67,70,68,72,67,64,60,57],
    [68,64.5,68,72,74,72,75,78,72,70,65,66,61],
    [70,72.5,71,76,74.5,77,78,79,76,74,72.5,69.5,68],
    [85,84,80,79,82,80,78.5,78,79.5,77,76,74,72],
    [76,78,81,82,83.5,84.4,83,82.5,83,81,80,78,77],
  ];
  const colors = palette === "dusk" ? ["#e59c81", "#b16e69", "#645678", "#384567", "#162340"]
    : ["#eab570", "#c46f4c", "#688775", "#2c6159", "#0a302e"];
  const bird = (cx, cy, size) => path(`M${cx - size} ${cy - size * .37}Q${cx - 4} ${cy - size * .31} ${cx} ${cy}Q${cx + 7} ${cy - 8} ${cx + size} ${cy - size * .6}`, ink, 2.6);
  return rays(110, x, y, 0, i => i % 3 ? 135 : 194, gold, .17) +
    dot(x, y, wide ? 90 : Math.min(76, h * .12), gold) +
    `<g transform="translate(${wide ? 292 : 0} ${wide ? -90 : 0})">${bird(113, h * .57, 21) + bird(157, h * .53, 16) + bird(185, h * .56, 11)}</g>` +
    ridges.map((ridge, i) => `<path d="M0 ${h}L${ridge.map((p, j) => `${j * w / 12} ${p * h / 100}`).join(" ")}L${w} ${h}Z" fill="${colors[i]}"/>`).join("") +
    repeat(w / 8, i => {
      const x = i * 8;
      const length = (17 + (i * 31 % 46)) * (.35 + Math.abs(x - w / 2) * 1.89 / w);
      const segment = x * 12 / w, index = Math.floor(segment);
      const y = h * (ridges[4][index] + (ridges[4][index + 1] - ridges[4][index]) * (segment - index)) / 100 + 6;
      return repeat(3, k => {
        const width = length * (.11 + .025 * k);
        return `<path d="M${x} ${y - length + k * length * .22}l-${width} ${length * .54}h${2 * width}Z" fill="${colors[4]}"/>`;
      });
    });
}

// Portrait layouts use the native 480-point print grid. The wide edition moves
// the illustration beside the title, avoiding a center crop of the chosen print.
export function renderCard({ countries, design, palette }, [width, height]) {
  const wide = width > height, square = width === height, story = height / width > 1.5;
  const w = wide ? 800 : 480, h = w * height / width;
  const colors = palettes[palette], [ground, ink, gold] = colors;
  const count = countries.length, prefix = count === 1 ? "COUNTRY" : "COUNTRIES";
  const line = count > 6 ? countries.slice(0, 5).join(" · ") + "  +" + (count - 5) : countries.join(" · ");
  const codes = (y, color) => type(line, w / 2, y, wide ? 15 : 16, color, wide ? 2 : 1.6);
  const poster = design === "poster";
  const center = wide ? 164 : 240;
  let art = `<rect width="${w}" height="${h}" fill="${ground}"/>`;
  if (poster) art += landscape(w, h, palette, ink, gold);
  art += border(w, h, ink, poster ? "#ffe6af" : gold, poster);
  art += brand(center, wide ? (poster ? 56 : 70) : story ? 84 : 48, ink);
  if (poster) {
    art += type(count, center, wide ? 153 : h * .30 - 8, wide ? 134 : Math.min(h * .29, 200), ink);
    art += type(prefix, center, wide ? 234 : h * .30 + Math.min(86, h * .14), 17, ink, 5);
    art += codes(h - (wide ? 40 : 53), "#fff1d5");
  } else if (wide) {
    art += type(design === "atlas" ? "My Passport" : "Stamp book", center, 150, 39, ink);
    art += star(center, 201, 10, gold);
    art += type(count, center, 256, 65, ink) + type(prefix, center, 307, 14, ink, 3);
    art += design === "atlas" ? map(countries, 530, 200, 460, colors) : stamps(countries, 528, 199, 460, 298, ground);
    art += codes(365, gold);
  } else if (design === "atlas") {
    const footer = h - (story ? 134 : 79);
    art += type("My Passport", 240, story ? 163 : square ? 100 : 119, square ? 43 : 52, ink);
    if (!square) art += ornament(240, story ? 233 : 171, gold);
    art += map(countries, 240, h * .495 + 3, 408, colors);
    art += codes((h * .495 + 65 + footer) / 2, gold);
    art += type(count, 240, footer - 11, 46, ink) + type(prefix, 240, footer + 23, 11, ink, 2.1);
  } else {
    const top = story ? 212 : square ? 133 : 155;
    const bottom = h - (story ? 154 : 92);
    art += type("Stamp book", 240, top - (story ? 61 : 43), square ? 40 : 48, ink);
    art += stamps(countries, 240, (top + bottom) / 2, 408, bottom - top, ground);
    art += ornament(240, h - (story ? 115 : 64), gold);
    art += type(count + " " + prefix, 240, h - (story ? 71 : 40), 13, ink, 1.1);
  }
  return png(`${root(width, height)} viewBox="0 0 ${w} ${h}">${art}</svg>`);
}
