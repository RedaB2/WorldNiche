// Original Passport Launch Week illustration. Run from this folder with Node and sharp.
import { readFile } from "node:fs/promises";
import sharp from "sharp";

const atlas = JSON.parse(await readFile(new URL(
  "../../../apps/ios/WorldNiche/Resources/GlobeCountries.geojson", import.meta.url
))).features;
const repeat = (n, draw) => Array.from({ length: n }, (_, i) => draw(i)).join("");
const rad = Math.PI / 180;
const { sin, cos, hypot } = Math;
const cream = "#fff3d4", gold = "#ffd276", pine = "#102f2a", shade = "#082620";
const path = (d, fill, options = "") => `<path d="${d}" fill="${fill}" ${options}/>`;
const line = (d, ink, width = 1, options = "") =>
  path(d, "none", `stroke="${ink}" stroke-width="${width}" ${options}`);
const dot = (x, y, r, fill) => `<circle cx="${x}" cy="${y}" r="${r}" fill="${fill}"/>`;
const star = (x, y, r, fill = gold) =>
  `<g transform="translate(${x} ${y}) scale(${r})">${path("M0 -1 Q.1 -.1 1 0 Q.1 .1 0 1 Q-.1 .1 -1 0 Q-.1 -.1 0 -1", fill)}</g>`;

// Orthographic projection centered over the eastern Atlantic. Carry the far side of
// each ring along the limb so the visible land never ends in a straight chord.
function project(lon, lat) {
  const a = (lon + 11) * rad, b = lat * rad, tilt = 22 * rad;
  const x = cos(b) * sin(a), y = cos(b) * cos(a) * sin(tilt) - sin(b) * cos(tilt);
  const behind = sin(b) * sin(tilt) + cos(b) * cos(a) * cos(tilt) < 0;
  const scale = 123 / (behind ? hypot(x, y) : 1);
  return [scale * x, scale * y, behind];
}

function coastline() {
  return atlas.map(({ geometry }) => {
    const polygons = geometry.type === "Polygon" ? [geometry.coordinates] : geometry.coordinates;
    return polygons.flat().map(ring => {
      const points = ring.map(([x, y]) => project(x, y));
      if (points.every(p => p[2])) return "";
      const shape = [];
      let last;
      for (const [x, y] of points) {
        if (last && hypot(x - last[0], y - last[1]) < 0.52) continue;
        shape.push(x.toFixed(2) + "," + y.toFixed(2));
        last = [x, y];
      }
      return shape.length > 2 ? "M" + shape.join(" ") + "Z" : "";
    }).join("");
  }).join("");
}

function grid() {
  function trace(fn) {
    let lift = true;
    return repeat(181, i => {
      const [x, y, hidden] = fn(i);
      const mark = hidden ? "" : (lift ? "M" : "L") + x.toFixed(2) + "," + y.toFixed(2);
      lift = hidden;
      return mark;
    });
  }
  return repeat(12, i => trace(j => project(i * 30, j - 90))) +
    repeat(5, i => trace(j => project(2 * j, i * 30 - 60)));
}

const earth = `
  <circle r="123" fill="${pine}" stroke="${gold}" stroke-width="3.5"/>
  ${line(grid(), "#c79d52", 1.25)}
  ${path(coastline(), gold, `stroke="${gold}" stroke-width="0.7" stroke-linejoin="round"`)}
  ${line(grid(), pine, 0.75, 'opacity=".26"')}
  <g transform="rotate(-14)">
    ${line("M-118 -32 C-249 -10 -188 26 0 26 C185 26 247 -11 118 -32", pine, 12)}
    ${line("M-118 -32 C-249 -10 -188 26 0 26 C185 26 247 -11 118 -32", gold, 6)}
    <g transform="translate(142 13) rotate(-11)">
      ${path("M31 0 Q29 -5 20 -5 H7 L-13 -28 H-20 L-10 -5 L-24 -4 L-31 -12 H-35 L-32 0 L-35 12 H-31 L-24 4 L-10 5 L-20 28 H-13 L7 5 H20 Q29 5 31 0", gold,
        `stroke="${pine}" stroke-width="5" paint-order="stroke" stroke-linejoin="round"`)}
    </g>
  </g>
  ${star(-122, -92, 18)}${star(-145, -69, 8)}${star(111, 89, 13)}
  ${star(126, 73, 6)}${star(83, -124, 9)}${star(-71, 124, 8)}
`;

function compass(r, ink) {
  return `<g transform="scale(${r / 100})">
    <circle r="58" fill="none" stroke="${ink}" stroke-width="3"/>
    ${repeat(8, i => `<g transform="rotate(${i * 45}) scale(${i % 2 ? 0.62 : 1})">
      ${path("M-19 -19 L0 -100 L19 -19 L0 -25Z", pine, `stroke="${ink}" stroke-width="3"`)}
      ${path("M0 -100 L19 -19 L0 -22Z", ink)}
    </g>`)}${dot(0, 0, 10, ink)}
  </g>`;
}

// Bound edge, stacked pages, cover and two ink plates for the gold tooling.
const cover = "M-205 -302 Q-224 -302 -224 -279 L-224 279 Q-224 302 -205 302 H187 Q220 302 220 269 V-269 Q220 -302 187 -302Z";
function passport() {
  return `
    <g transform="translate(9 16)">${path(cover, shade, `stroke="${shade}" stroke-width="5"`)}</g>
    ${repeat(6, i => `<g transform="translate(${9 - i * 1.4} ${13 - i * 2})">
        ${path(cover, i % 2 ? "#fff0ca" : "#d9bb86")}
    </g>`)}
    ${path(cover, "#124439")}
    ${path("M-180 -302 V302 H-205 Q-224 302 -224 279 V-279 Q-224 -302 -205 -302Z", pine)}
    ${line("M-187 -302 V302 M-179 -302 V302", shade, 3)}
    ${line("M-177 -302 V302 M-211 -299 V299", "#487160", 1.7)}
    ${line("M-195 -298 V298", "#66846b", 1.8, 'stroke-dasharray="6 5"')}
    <g transform="translate(20 0)">
      ${repeat(4, i => `<g transform="scale(${i % 2 ? -1 : 1} ${i > 1 ? -1 : 1})">
        ${line("M0 -272 H138 A32 32 0 0 0 170 -240 V0", "#d8aa59", 2.2)}
        ${line("M0 -266 H132 A38 38 0 0 0 164 -234 V0", "#dbb869", 1)}
        ${star(159, -261, 10)}
      </g>`)}
      ${repeat(36, i => line(`M-162 ${-233 + i * 4} Q-64 ${-119 - i * 3} 0 ${-198 - i * 1.8} Q64 ${-119 - i * 3} 162 ${-233 + i * 4}`, "#578067", 0.75, 'opacity=".45"'))}
      <g transform="translate(0 -216)">${compass(36, gold)}</g>
      ${line("M-101 -216 H-45 M45 -216 H101", gold, 1.5)}
      ${star(-109, -216, 6)}${star(109, -216, 6)}
      <g transform="translate(0 -24) scale(.843)">${earth}</g>
      ${repeat(36, i => line(`M-162 ${108 + i * 3.35} Q0 ${282 - i * 1.8} 162 ${108 + i * 3.35}`, "#54846a", 0.75, 'opacity=".52"'))}
      ${star(0, 208, 17)}${star(-30, 208, 8)}${star(30, 208, 8)}
      ${line("M-94 208 H-46 M46 208 H94", gold, 1.5)}
    </g>`;
}

function teeth() {
  let d = "M0 0";
  for (const [count, dx, dy] of [[17, 1, 0], [21, 0, 1], [17, -1, 0], [21, 0, -1]]) {
    d += repeat(count, () => `l${4 * dx} ${4 * dy}a6 6 0 0 0 ${12 * dx} ${12 * dy}l${4 * dx} ${4 * dy}`);
  }
  return d + "Z";
}

// A miniature landscape in the colors of the Passport poster print.
function landscape() {
  const blue = "#155761", dusk = "#256f72", coral = "#ed5833";
  return `
    ${path("M0 0 H340 V420 H0Z", "#ffcb74")}
    ${repeat(64, i => line("M123 106 V-143", "#ffdf99", i % 2 ? 1.5 : 4,
      `transform="rotate(${i * 360 / 64} 123 106)"`))}
    ${dot(123, 106, 66, coral)}
    ${path("M0 114 H48 Q73 114 78 121 H100 L117 124 H0Z M255 107 H340 V116 H228Z M235 100 H287 L271 95 H258Z M34 142 H114 L83 138 H49Z", cream)}
    ${repeat(3, i => `<g transform="translate(${215 + 37*i} ${[80, 55, 90][i]}) scale(${[1, .68, .53][i]})">
      ${path("M-20 -7 Q-8 -9 0 -1 Q10 -15 25 -12 Q10 -8 0 6 Q-9 -4 -20 -7", pine)}
    </g>`)}
    ${path("M-10 192 L91 166 L141 186 L263 155 L322 143 L360 155 V255 H0Z", "#ed9050")}
    ${path("M-10 184 L88 208 L288 173 L347 153 L345 242 H0Z", "#cb6140")}
    ${path("M-10 229 Q97 201 170 120 L179 121 L185 118 L197 119 L205 117 L216 121 Q269 187 350 203 L350 244 H-10Z", dusk)}
    ${path("M40 221 Q95 195 170 120 L186 121 L178 141 L188 138 L157 173 L178 160 L159 183 L194 159 L160 195 L174 190 L124 224Z", "#83b8a3")}
    ${path("M121 166 Q141 152 170 120 L179 121 L185 118 L197 119 L205 117 L216 121 Q235 146 265 163 L227 146 L237 160 L208 140 L221 166 L199 143 L192 156 L193 137 L165 165 L171 151 L140 175 L154 151Z", cream)}
    ${path("M198 125 L216 121 L246 151 L223 136 L229 147 L206 132 L211 144Z M193 137 L174 146 L194 129Z", "#ffd795")}
    ${path("M209 157 L267 199 L238 185 L261 204 L246 200 L257 218 L232 192Z M196 177 L182 209 L168 217Z", blue)}
    ${path("M0 174 L49 183 L78 194 L112 197 L138 210 L176 214 L204 211 L249 193 L314 181 L350 164 V251 H0Z", blue)}
    ${path("M0 202 Q91 231 186 222 Q257 221 340 193 V314 H0Z", "#619b84")}
    ${path("M0 237 H340 V420 H0Z", "#68bcc0")}
    ${path("M0 252 H195 L145 257 H53 L118 263 H340 V420 H0Z", "#2e8b8b")}
    ${path("M0 279 L221 283 L171 288 L340 282 V420 H0Z", "#19747c")}
    ${path("M0 323 L141 320 L67 328 L340 313 V420 H0Z", blue)}
    ${repeat(28, i => {
      const x = 122 + 12 * cos(i * 43), y = 238 + i * 4.8, l = 12 + i + 17 * sin(i * 2);
      return line(`M${x - l} ${y}h${l * 2}`, i % 3 ? "#f5b853" : cream, 1.9 + (i % 3));
    })}
    ${repeat(40, i => line(`M${(i * 79) % 340} ${242 + i * 3.6} h${10 + i % 13 * 3}`, "#c1dfc8", 1.6))}
    ${path("M-10 194 L54 216 L71 228 L136 235 L166 243 H0Z M350 216 L318 218 L269 233 L197 251 H350Z", "#113f40")}
    <g transform="translate(195 300)">
      ${path("M-38 0 H40 L29 10 H-25Z", pine)}
      ${path("M-32 2 H34 L27 6 H-19Z", coral)}
      ${path("M-30 -5 L1 -69 Q-7 -31 1 -5Z M5 -61 Q27 -44 32 -5 H5Z", cream)}
      ${line("M2 -76 V0", pine, 2)}
      ${path("M2 -76 L-21 -70 L2 -65Z", coral)}
      ${path("M-24 12 H34 L-17 16 L19 20 L-9 23Z", pine)}
    </g>
    ${path("M-10 308 L30 317 L68 352 L148 368 L236 351 L260 331 L299 315 L340 307 V427 H0Z", "#102e2d")}
    ${repeat(38, i => {
      const x = (i * 103) % 353, edge = Math.abs(x - 156) / 170;
      const y = 380 - 49 * edge;
      const h = (24 + (i * 37) % 101) * edge ** 2 + 16;
      return `<g transform="translate(${x} ${y}) scale(${h / 100})">
        ${path("M0 -100 L-11 -63 L-6 -66 L-18 -42 L-10 -46 L-24 -18 L-16 -22 L-29 0 H29 L16 -22 L24 -18 L10 -46 L18 -42 L6 -66 L11 -63Z", "#102e2d")}
      </g>`;
    })}
    ${star(170, 376, 14)}${star(142, 376, 5)}${star(198, 376, 5)}
    ${line("M64 376 H130 M210 376 H276", gold, 1.4)}
  `;
}

const stamp = `
  ${path(teeth(), cream)}
  <clipPath id="scene"><rect x="24" y="24" width="292" height="372"/></clipPath>
  <g clip-path="url(#scene)">${landscape()}</g>
  ${line("M20 20 H320 V400 H20Z", pine, 2.5)}
`;

// A faint nautical chart underneath the booklet.
function chart() {
  const xy = (lon, lat) => [14 * (lon + 31), 16 * (25 - lat)];
  return atlas.map(({geometry}) => {
    const polygons = geometry.type === "Polygon" ? [geometry.coordinates] : geometry.coordinates;
    return polygons.flat().map(ring => {
      if (!ring.some(([x, y]) => x > -120 && x < 60 && y > -60 && y < 80)) return "";
      const points = ring.map(([x, y]) => xy(x, y).map(Math.round).join(","));
      const d = points.filter((p, i) => p !== points[i - 1]).join(" ");
      return "M" + d + "Z";
    }).join("");
  }).join("");
}

const shores = chart();

// Keep the area beneath the event title quiet in both placements.
function paper(tall) {
  const route = tall
    ? "M-40 885 C330 1140 386 1030 298 988 C221 949 128 1060 251 1114 C475 1212 920 880 762 530 C640 227 786 219 960 126"
    : "M-30 484 Q231 456 335 288 C449 107 224 73 246 243 C277 485 1087 606 1308 300 Q1407 140 1640 129";
  return `
    <rect width="100%" height="100%" fill="#a1c6b5"/>
    <g transform="translate(${tall ? "447 580" : "760 350"}) rotate(-13)">
      ${path(shores, "#f6f4cd", 'stroke="#3e8475" stroke-width="1.5" stroke-linejoin="round" opacity=".33"')}
      <g opacity=".28">
        ${repeat(28, i => line(`M${(i - 14) * 114} -1500 Q${(i - 14) * 56} 0 ${(i - 14) * 114} 1500`, "#497662", 1.05))}
        ${repeat(28, i => line(`M-1500 ${(i - 14) * 114} Q0 ${(i - 14) * 56} 1500 ${(i - 14) * 114}`, "#497662", 1.05))}
      </g>
    </g>
    ${line(route, "#2b6958", 4, 'stroke-dasharray="10 14" stroke-linecap="round"')}
  `;
}

function layout(tall) {
  return [
    [paper(tall), ""],
    [passport(), tall ? "translate(365 561) rotate(-12) scale(1.13)" : "translate(677 379) rotate(-12)"],
    [stamp, tall ? "translate(603 830) rotate(12) scale(1.1) translate(-170 -210)" :
      "translate(1012 421) rotate(12) translate(-170 -210)"]
  ];
}

function noise(data) {
  let state = 571;
  const random = () => {
    state = (Math.imul(1664525, state) + 1013904223) >>> 0;
    return state / 4294967296;
  };
  for (let i = 0; i < data.length; i += 3) {
    const grain = 14 * (random() + random() - 1);
    for (let j = i; j < i + 3; ++j) data[j] = Math.max(0, Math.min(255, data[j] + grain));
  }
}

async function render(tall, scale) {
  const w = tall ? 900 : 1600, h = tall ? 1600 : 900;
  const width = w * scale, height = h * scale;
  const layers = [];
  for (const [index, [shapes, transform]] of layout(tall).entries()) {
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${w} ${h}">
      <g transform="${transform}">${shapes}</g></svg>`;
    const input = await sharp(Buffer.from(svg)).png().toBuffer();
    if (index) {
      for (const [offset, blur, opacity] of [[14, 19, 0.34], [4, 3, 0.29]]) {
        const alpha = await sharp(input).extractChannel("alpha").blur(scale * blur).linear(opacity).raw().toBuffer();
        const shadow = await sharp({create: {width, height, channels: 3, background: shade}})
          .joinChannel(alpha, {raw: {width, height, channels: 1}}).png().toBuffer();
        layers.push({input: shadow, top: Math.round(scale * offset), left: Math.round(scale * offset / 2)});
      }
    }
    layers.push({input});
  }
  const {data, info} = await sharp(layers.shift().input).composite(layers).removeAlpha().raw().toBuffer({resolveWithObject: true});
  noise(data);
  await sharp(data, {raw: info}).withIccProfile("srgb").png({ compressionLevel: 9, adaptiveFiltering: true })
    .toFile(tall ? "detail.png" : "card.png");
}

for (const tall of [false, true]) await render(tall, 1.6);
