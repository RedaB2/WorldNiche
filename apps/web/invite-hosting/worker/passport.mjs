import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";

const css = readFileSync(new URL("./passport.css", import.meta.url), "utf8");
const styleHash = createHash("sha256").update(css).digest("base64");
const formats = { portrait: [1080, 1350], square: [1080, 1080], story: [1080, 1920] };
const copy = {
  en: {
    atlas: "My Passport", stamps: "Stamp book", poster: "Travel poster",
    country: "country", countries: "countries", label: "Shared Passport",
    full: "View full size", store: "Get the app", privacy: "Privacy", help: "Support",
    note: "Anyone with this link can view this selection for up to seven days. Saved previews may last longer.",
    missing: "Passport unavailable", expired: "This link may have expired or been revoked. Ask the sender for a new link.",
    outage: "Can’t load this Passport", retry: "Please try again in a moment.", home: "Visit WorldNiche",
  },
  fr: {
    atlas: "Mon passeport", stamps: "Carnet de timbres", poster: "Affiche de voyage",
    country: "pays", countries: "pays", label: "Passeport partagé",
    full: "Voir en grand", store: "Obtenir l’app", privacy: "Confidentialité", help: "Assistance",
    note: "Toute personne disposant du lien peut voir cette sélection pendant sept jours au maximum. Les aperçus enregistrés peuvent subsister.",
    missing: "Passeport indisponible", expired: "Ce lien a peut-être expiré ou été révoqué. Demandez un nouveau lien à l’expéditeur.",
    outage: "Impossible de charger le passeport", retry: "Veuillez réessayer dans un instant.", home: "Découvrir WorldNiche",
  },
  es: {
    atlas: "Mi pasaporte", stamps: "Álbum de sellos", poster: "Póster de viaje",
    country: "país", countries: "países", label: "Pasaporte compartido",
    full: "Ver en tamaño completo", store: "Obtener la app", privacy: "Privacidad", help: "Ayuda",
    note: "Cualquiera con el enlace puede ver esta selección durante siete días como máximo. Las vistas previas guardadas pueden durar más.",
    missing: "Pasaporte no disponible", expired: "El enlace puede haber caducado o haberse revocado. Pide un nuevo enlace a quien te lo envió.",
    outage: "No se pudo cargar el pasaporte", retry: "Vuelve a intentarlo en un momento.", home: "Visitar WorldNiche",
  },
};

function language(request) {
  const values = request.headers.get("accept-language") ?? "";
  return values.split(",").map(part => {
    const [tag, q = "1"] = part.trim().toLowerCase().split(/;\s*q=/);
    return { lang: tag.split("-")[0], weight: Number(q) };
  }).filter(({ lang, weight }) => Object.hasOwn(copy, lang) && weight > 0)
    .sort((a, b) => b.weight - a.weight)[0]?.lang ?? "en";
}

function snapshot(data, catalog) {
  if (data === null) return null;
  const { countries, design, palette, format } = data;
  if (Object.keys(data).length !== 4 || !["atlas", "stamps", "poster"].includes(design)
    || !["pine", "paper", "clay", "dusk"].includes(palette)
    || typeof format !== "string" || !Object.hasOwn(formats, format)
    || !Array.isArray(countries) || countries.length < 1 || countries.length > 12
    || !countries.every((code, i) => typeof code === "string" && /^[A-Z]{2}$/.test(code)
      && Object.hasOwn(catalog, code) && (!i || code > countries[i - 1]))) {
    throw new Error("Invalid Passport");
  }
  return { countries, design, palette, format };
}

const escape = value => value.replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

function page({ data, lang, status, token, catalog, appID, appLinks, origin }) {
  const t = copy[lang];
  let title = status === 503 ? t.outage : t.missing;
  let metadata = "";
  let content = `<main class="error"><div><span class="eyebrow">${t.label}</span><h1>${title}</h1>
    <p>${status === 503 ? t.retry : t.expired}</p><a href="/">${t.home} <span aria-hidden="true">↗</span></a></div></main>`;
  if (data) {
    const { countries, design, format } = data;
    const [width, height] = formats[format];
    const count = countries.length + " " + (countries.length === 1 ? t.country : t.countries);
    const names = countries.map(id => escape(catalog[id])).join(", ");
    title = t[design] + " · " + count;
    const image = origin + "/p-og/" + token + ".png";
    const card = "/p-card/" + token + ".png";
    metadata = `<meta property="og:title" content="${title}">
  <meta property="og:site_name" content="WorldNiche">
  <meta property="og:type" content="website">
  <meta property="og:description" content="${names}">
  <meta property="og:image" content="${image}">
  <meta property="og:image:type" content="image/png">
  <meta property="og:image:width" content="1200">
  <meta property="og:image:height" content="630">
  <meta property="og:image:alt" content="${t[design]} · ${names}">
  <meta name="twitter:card" content="summary_large_image">
  ${appLinks ? `<meta name="apple-itunes-app" content="app-id=${appID}, app-argument=${origin}/p/${token}">` : ""}`;
    content = `<main class="passport">
      <a class="print ${format}" href="${card}">
        <img src="${card}" alt="${t[design]}" width="${width}" height="${height}">
        <span>${t.full} <span aria-hidden="true">↗</span></span>
      </a>
      <section>
        <span class="eyebrow">${t.label}</span>
        <h1>${count}</h1>
        <ul lang="en" class="${countries.length > 7 ? "long" : "short"}">${countries.map(id => `<li><span aria-hidden="true">${id}</span>${escape(catalog[id])}</li>`).join("")}</ul>
        <p>${t.note}</p>
      </section>
    </main>`;
  }
  return `<!doctype html>
<html lang="${lang}">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <meta name="referrer" content="no-referrer">
  <meta name="robots" content="noindex,nofollow,noarchive,noimageindex">
  <title>${title} · WorldNiche</title>
  ${metadata}
  <link rel="apple-touch-icon" href="/landing/assets/apple-touch-icon.png">
  <link rel="icon" href="/landing/assets/favicon.png" type="image/png">
  <style>${css}</style>
</head>
<body>
  <header>
    <a class="brand" href="/"><img src="/landing/assets/apple-touch-icon.png" width="38" height="38" alt="">WorldNiche</a>
    <a class="store" href="https://apps.apple.com/app/id${appID}" rel="noreferrer">${t.store} <span aria-hidden="true">↗</span></a>
  </header>
  ${content}
  <footer><a href="/privacy">${t.privacy}</a><a href="/support">${t.help}</a></footer>
</body>
</html>`;
}

export function createPassportHandler({ lookup, catalog, appID, appLinks, origin = "https://worldniche.app" }) {
  return async request => {
    const url = new URL(request.url);
    const kind = /^\/(p|p-data|p-og|p-card)(?:\/|$)/.exec(url.pathname)?.[1];
    if (!kind) return null;
    const headers = new Headers({
      "cache-control": "private, no-store", "cdn-cache-control": "no-store", "vercel-cdn-cache-control": "no-store",
      "referrer-policy": "no-referrer", "x-content-type-options": "nosniff", "x-frame-options": "DENY",
      "x-robots-tag": "noindex, nofollow, noarchive, noimageindex", vary: "Accept-Language",
      "permissions-policy": "camera=(), microphone=(), geolocation=()",
      "content-security-policy": `default-src 'none'; style-src 'sha256-${styleHash}'; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`,
    });
    if (request.method !== "GET" && request.method !== "HEAD") {
      headers.set("allow", "GET, HEAD");
      return new Response(null, { status: 405, headers });
    }
    const isImage = kind === "p-og" || kind === "p-card";
    const match = (isImage ? /^\/p-(?:og|card)\/([a-f0-9]{64})\.png$/ : /^\/p(?:-data)?\/([a-f0-9]{64})$/).exec(url.pathname);
    const token = match && !url.search && !url.hash ? match[1] : null;
    let status = 404, data = null, body = null;
    // Check the capability on every access, including image and HEAD requests.
    // Only the immutable atlas and renderer are reusable across requests.
    try {
      if (token) data = snapshot(await lookup(token), catalog);
      if (data) {
        if (isImage) {
          const { renderCard } = await import("./passport-art.mjs");
          body = renderCard(data, kind === "p-og" ? [1200, 630] : formats[data.format]);
        }
        status = 200;
      }
    } catch { status = 503; data = null; }
    if (kind === "p") {
      const lang = language(request);
      headers.set("content-language", lang);
      headers.set("content-type", "text/html; charset=utf-8");
      body = page({ data, lang, status, token, catalog, appID, appLinks, origin });
    } else if (kind === "p-data") {
      headers.set("content-type", "application/json");
      body = JSON.stringify(data);
    } else if (body) {
      headers.set("content-type", "image/png");
      // Standalone PNGs use the browser's image viewer and its inline zoom
      // styles. HTML only permits the single stylesheet whose hash we supply.
      headers.set("content-security-policy", "default-src 'none'; img-src 'self'; style-src-attr 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'");
    }
    headers.set("content-length", String(body ? Buffer.byteLength(body) : 0));
    return new Response(request.method === "HEAD" ? null : body, { status, headers });
  };
}
