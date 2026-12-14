import {only, providerBody, record, selection, shortlistInput, validCountries} from "./shortlist.ts";

type Configuration = {
  supabaseURL?: string;
  publicKey?: string;
  serviceKey?: string;
  enabled?: boolean;
  model?: string;
  openaiKey?: string;
  report?: (event: {event: "where_next"; reason: string}) => void;
};
type Fetch = (url: string, init: RequestInit) => Promise<Response>;
const headers = {"Content-Type": "application/json", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"};
const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), {status, headers});
const stale = () => reply(409, {error: "consent_changed"});
function deferred(seconds: unknown = 60) {
  const response = reply(429, {error: "try_later"});
  const valid = typeof seconds === "number" && Number.isSafeInteger(seconds) && seconds > 0 && seconds <= 86400;
  response.headers.set("Retry-After", valid ? String(seconds) : "60");
  return response;
}
const unavailable = () => reply(503, {error: "unavailable"});
const invalid = () => reply(400, {error: "invalid_request"});
const unauthorized = () => reply(401, {error: "sign_in_required"});
function uuid(value: unknown): value is string {
  return typeof value === "string" && /^[a-f\d]{8}-[a-f\d]{4}-[a-f\d]{4}-[a-f\d]{4}-[a-f\d]{12}$/i.test(value);
}

async function readJSON(message: Request | Response, maxBytes: number): Promise<unknown> {
  if (!message.body) throw new Error("Missing body");
  const reader = message.body.getReader();
  const buffer = new Uint8Array(maxBytes);
  let count = 0;
  try {
    while (true) {
      const {done, value} = await reader.read();
      if (done) break;
      if (count + value.byteLength > buffer.length) {
        await reader.cancel();
        throw new Error("Body too large");
      }
      buffer.set(value, count);
      count += value.byteLength;
    }
  } finally { reader.releaseLock(); }
  return JSON.parse(new TextDecoder("utf-8", {fatal: true}).decode(buffer.subarray(0, count)));
}

async function fingerprint(value: unknown) {
  const bytes = new TextEncoder().encode(JSON.stringify(value));
  const digest = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(digest), byte => byte.toString(16).padStart(2, "0")).join("");
}

// Return only the two counters needed for settlement. Unknown usage keeps
// the full reservation, including on timeouts and incomplete generations.
function usage(result: unknown) {
  if (!record(result) || !record(result.usage)) return;
  const {input_tokens, output_tokens} = result.usage;
  if (typeof input_tokens !== "number" || !Number.isSafeInteger(input_tokens) || input_tokens < 1 || input_tokens > 10000 ||
      typeof output_tokens !== "number" || !Number.isSafeInteger(output_tokens) || output_tokens < 1 || output_tokens > 96) return;
  return {input_tokens, output_tokens};
}

export function createHandler(config: Configuration, fetcher: Fetch = fetch) {
  const {supabaseURL, publicKey, serviceKey, openaiKey, model = "gpt-6-luna"} = config;
  const rpc = `${supabaseURL}/rest/v1/rpc/`;
  // Diagnostics are fixed labels only. Suppress repeated warnings locally,
  // while all quota decisions are shared across workers in Postgres.
  const warnings = new Map<string, number>();
  function warn(reason: string) {
    const now = Date.now();
    if (now < (warnings.get(reason) ?? 0)) return;
    warnings.set(reason, now + 60000);
    config.report?.({event: "where_next", reason});
  }
  function post(url: string, body: unknown, authorization: string, apikey?: string) {
    return fetcher(url, {
      method: "POST", body: JSON.stringify(body), redirect: "error", signal: AbortSignal.timeout(apikey ? 5000 : 12000),
      headers: {"Content-Type": "application/json", Authorization: authorization, ...(apikey ? {apikey} : {})},
    });
  }

  return async (request: Request) => {
    if (request.method !== "POST") return reply(405, {error: "method_not_allowed"});
    const authorization = request.headers.get("Authorization") ?? "";
    if (!/^Bearer [^\s]+$/.test(authorization) || authorization.length > 8192) return unauthorized();
    if (!publicKey || !supabaseURL || !/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(supabaseURL)) return unavailable();
    const body = await readJSON(request, 8192).catch(() => null);
    if (!record(body) || !uuid(body.owner)) return invalid();
    const owner = body.owner.toLowerCase();
    const {action, version} = body;
    if (action !== "enable" && action !== "disable" && action !== "refresh" && action !== "status") return invalid();
    const versioned = action === "enable" || action === "refresh";
    if (versioned && !uuid(version)) return invalid();
    if (!only(body, ["action", "owner", ...(versioned ? ["version"] : []), ...(action === "refresh" ? ["profile"] : [])])) return invalid();
    // The kill switch and missing provider credentials never block withdrawal.
    if (versioned && (!config.enabled || !openaiKey || !serviceKey || model !== "gpt-6-luna")) return unavailable();
    try {
      const access = await post(rpc + "where_next_access", {p_owner: owner, p_action: action, p_version: version ?? null},
        authorization, publicKey);
      const state = await readJSON(access, 4096);
      if (!record(state)) return unavailable();
      if (!access.ok) {
        if (access.status === 401 || state.code === "28000") return unauthorized();
        if (access.status === 403 || state.code === "42501") return reply(403, {error: "forbidden"});
        if (access.status === 429 || state.code === "P0001") {
          warn("access_limit");
          return deferred();
        }
        return unavailable();
      }
      if (state.status === "stale") return stale();
      if (state.owner !== owner || !uuid(state.version) || typeof state.enabled !== "boolean") return unavailable();
      const consent = {owner, version: state.version, enabled: state.enabled};
      if (action !== "refresh") return reply(200, consent);
      if (!state.enabled || !uuid(version) || state.version !== version.toLowerCase()) return stale();
      if (!uuid(state.session)) return unavailable();
      const input = shortlistInput(body.profile);
      if (!input) return invalid();
      if (!input.eligible.length) return reply(422, {error: "no_eligible_countries"});
      const requestBody = providerBody(model, input);
      if (new TextEncoder().encode(JSON.stringify(requestBody)).byteLength > 8192) {
        warn("prompt_limit");
        return unavailable();
      }
      const parameters = {p_owner: owner, p_version: version, p_session: state.session,
        p_rank_hash: input.ranking === undefined ? undefined : await fingerprint([owner, state.version, input.ranking]),
        p_hash: await fingerprint([owner, state.version, model, input])};
      async function cache(claim: string | null, countries: string[] | null, counters?: ReturnType<typeof usage>) {
        const response = await post(rpc + "where_next_cache", {...parameters, p_claim: claim, p_countries: countries, p_usage: counters},
          `Bearer ${serviceKey}`, serviceKey);
        const value = await readJSON(response, 4096);
        if (!response.ok || !record(value)) throw new Error("Cache unavailable");
        return value;
      }

      // A current, charged reservation is the only path to the paid endpoint.
      let result = await cache(null, null);
      if (result.status === "reserved" && only(result, ["status", "claim"]) && uuid(result.claim)) {
        const response = await post("https://api.openai.com/v1/responses", requestBody, `Bearer ${openaiKey}`);
        if (!response.ok) {
          warn("provider_failure");
          await response.body?.cancel();
          return unavailable();
        }
        const output = await readJSON(response, 32768);
        const countries = selection(output, input);
        if (!countries) { warn("invalid_shortlist"); return unavailable(); }
        const counters = usage(output);
        if (!counters) warn("missing_usage");
        result = await cache(result.claim, countries, counters);
      }
      if (result.status === "stale") return stale();
      if (result.status === "deferred") {
        const reason = result.reason;
        if (reason === "account_day" || reason === "global_burst" || reason === "global_day" || reason === "budget") warn(reason);
        return deferred(result.retryAfter);
      }
      if (result.status !== "ready" || !validCountries(result.countries, input) ||
          typeof result.expiresAt !== "number" || !Number.isSafeInteger(result.expiresAt) ||
          result.expiresAt <= Date.now() / 1000 || result.expiresAt > Date.now() / 1000 + 7 * 86400 + 60) return unavailable();
      return reply(200, {...consent, countries: result.countries, expiresAt: result.expiresAt});
    } catch {
      warn("request_failure");
      return unavailable();
    }
  };
}
