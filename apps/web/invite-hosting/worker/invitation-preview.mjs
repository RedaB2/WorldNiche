// Server-only, read-only metadata. Never use a service-role key for link previews.
function metadataLookup({ serviceURL, publicAPIKey }, name, fetcher) {
  const unavailable = async () => { throw new Error("Preview unavailable"); };
  let endpoint;
  try {
    const url = new URL(serviceURL);
    if (url.protocol !== "https:" || url.username || url.password || url.pathname !== "/" || url.search || url.hash) return unavailable;
    const isPublishable = /^sb_publishable_[A-Za-z0-9_-]{20,}$/.test(publicAPIKey ?? "");
    let isAnon = false;
    if (!isPublishable && publicAPIKey?.split(".").length === 3) {
      isAnon = JSON.parse(Buffer.from(publicAPIKey.split(".")[1], "base64url").toString()).role === "anon";
    }
    if (!isPublishable && !isAnon) return unavailable;
    endpoint = new URL("/rest/v1/rpc/" + name, url);
  } catch { return unavailable; }
  return async token => {
    if (!/^[0-9a-f]{64}$/.test(token)) return null;
    const response = await fetcher(endpoint, {
      method: "POST", headers: { apikey: publicAPIKey, "content-type": "application/json" },
      body: JSON.stringify({ p_token: token }), signal: AbortSignal.timeout(1500), redirect: "error", cache: "no-store",
    });
    if (!response.ok) return unavailable();
    return response.json();
  };
}

export function createInvitationLookup(config, fetcher = fetch) {
  const lookup = metadataLookup(config, "invitation_link_metadata", fetcher);
  return async token => {
    try { return (await lookup(token))?.display_name ?? null; }
    catch { return null; }
  };
}

// The build preview must never proxy production Passport capabilities.
export function createPassportLookup(config, environment, fetcher = fetch) {
  return metadataLookup(environment === "production" ? config : {}, "passport_link_preview", fetcher);
}
