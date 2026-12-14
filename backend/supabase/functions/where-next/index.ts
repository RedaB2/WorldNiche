import {createHandler} from "./handler.ts";

Deno.serve(createHandler({
  supabaseURL: Deno.env.get("SUPABASE_URL"),
  publicKey: Deno.env.get("SUPABASE_ANON_KEY"),
  serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"),
  enabled: Deno.env.get("WHERE_NEXT_ENABLED") === "true",
  model: Deno.env.get("WHERE_NEXT_MODEL"),
  openaiKey: Deno.env.get("WHERE_NEXT_OPENAI_KEY"),
  report: event => console.warn(JSON.stringify(event)),
}));
