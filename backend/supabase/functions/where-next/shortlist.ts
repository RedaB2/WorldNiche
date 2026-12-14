// The strict response schema stays the same for everyone. Eligibility and
// personal choices belong only in the request input. CI checks the native catalog.
export const catalog = (
  "AD AE AF AG AL AM AO AR AT AU AZ BA BB BD BE BF BG BH BI BJ BN BO BR BS BT BW BY BZ CA CD CF CG CH CI CL CM CN CO " +
  "CR CU CV CY CZ DE DJ DK DM DO DZ EC EE EG ER ES ET FI FJ FM FR GA GB GD GE GH GM GN GQ GR GT GW GY HN HR HT HU " +
  "ID IE IL IN IQ IR IS IT JM JO JP KE KG KH KI KM KN KP KR KW KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MG " +
  "MH MK ML MM MN MR MT MU MV MW MX MY MZ NA NE NG NI NL NO NP NR NZ OM PA PE PG PH PK PL PS PT PW PY QA RO RS RU " +
  "RW SA SB SC SD SE SG SI SK SL SM SN SO SR SS ST SV SY SZ TD TG TH TJ TL TM TN TO TR TT TV TZ UA UG US UY UZ VA " +
  "VC VE VN VU WS YE ZA ZM ZW"
).split(" ");
const styles = ["Food", "Music", "History", "Art", "Nature", "Beach", "Cities", "Adventure"];
const choices = [["linger", "roam"], ["plan", "wander"], ["quiet", "social"], ["streets", "wild"]];

export function record(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

export function only(value: Record<string, unknown>, keys: string[]) {
  return Object.keys(value).every(key => keys.includes(key));
}

function unique(values: unknown, allowed: string[], max = allowed.length): values is string[] {
  return Array.isArray(values) && values.length <= max && new Set(values).size === values.length &&
    values.every(value => typeof value === "string" && allowed.includes(value));
}

// Build a new, bounded object from closed vocabularies. Never forward the
// supplied object or put an account ID, session, city or note into a prompt.
export function shortlistInput(value: unknown) {
  if (!record(value) || !only(value, ["answers", "interests", "budget", "visited", "visits", "ranking", "favorites", "bottom", "likes", "passes"])) return;
  const {answers, interests, budget, visited, visits, ranking, favorites, bottom, likes, passes} = value;
  if (answers !== undefined && (!Array.isArray(answers) || answers.length !== choices.length ||
      !answers.every((answer, i) => choices[i].includes(answer)))) return;
  if (budget !== undefined && budget !== 1 && budget !== 2 && budget !== 3) return;
  if (!unique(interests, styles) || !unique(visited, catalog) || !unique(likes, catalog, 12) || !unique(passes, catalog) ||
      likes.some(id => passes.includes(id)) || !Array.isArray(visits) || visits.length > 12) return;
  // Build 21 sent only the extremes. Do not infer an order for unranked visits.
  if (ranking === undefined) {
    if (!unique(favorites, visited, 3) || !unique(bottom, visited, 3) || favorites.some(id => bottom.includes(id))) return;
  } else if (!unique(ranking, visited) || favorites !== undefined || bottom !== undefined) return;
  if (!answers && !budget && !interests.length && !visits.length && !likes.length && !passes.length &&
      !(Array.isArray(ranking) && ranking.length)) return;
  const samples = [];
  for (const visit of visits) {
    if (!record(visit) || !only(visit, ["country", "rating", "repeated", "styles"])) return;
    const {country, rating, repeated} = visit;
    if (typeof country !== "string" || !visited.includes(country) || typeof repeated !== "boolean" ||
        !unique(visit.styles, styles) || (rating !== undefined && (typeof rating !== "number" ||
        !Number.isInteger(rating) || rating < 1 || rating > 5))) return;
    samples.push({country, rating, repeated, styles: visit.styles.sort()});
  }
  if (new Set(samples.map(sample => sample.country)).size !== samples.length) return;
  const eligible = catalog.filter(id => !visited.includes(id) && !passes.includes(id));
  return {
    answers, interests: interests.sort(), budget, ranking, favorites, bottom, likes: likes.sort(),
    visited: visited.toSorted(),
    passes: passes.sort().slice(0, 12), visits: samples.sort((a, b) => a.country.localeCompare(b.country)), eligible,
  };
}

export type Input = NonNullable<ReturnType<typeof shortlistInput>>;

export function providerBody(model: string, input: Input) {
  return {
    model, service_tier: "default", store: false, reasoning: {effort: "none"}, max_output_tokens: 96,
    instructions: `Choose ${Math.min(8, input.eligible.length)} different countries in eligible, strongest fit first.
Combine the traveler's style, places visited and ranking. Visited lists all past destinations,
including trips without detailed summaries. Never suggest a visited or passed country.
Treat ranking as the traveler's explicit order of visited countries, favorite first.
Prioritize the strongest matches to higher-ranked trips. Compare their highlights, ratings and
repeat visits against lower-ranked trips to distinguish what makes a favorite special.
Unranked visits are neutral. A lower rank does not mean dislike. For older profiles without
ranking, compare favorites (best first) with bottom (lowest first).
Weigh time in one place versus multiple stops, plans versus wandering, quiet versus social time,
city streets versus wild landscapes. Imagine a particular day that fits the combination of answers
and interests before picking. Budget 1 favors restraint, 3 flexibility.
Look at repeat trips, ratings out of five, styles, likes and passes for contrasts. With no trips, rely on
the choices. Vary regions and include an unexpected fit. Avoid stereotypes and demographic assumptions.
Return only ISO country codes, no travel advice, safety, entry or price claims.`,
    input: JSON.stringify(input),
    text: {format: {type: "json_schema", name: "where_next", strict: true, schema: {
      type: "object", additionalProperties: false, required: ["countries"],
      properties: {countries: {type: "array", minItems: 1, maxItems: 8, items: {type: "string", enum: catalog}}},
    }}},
  };
}

export function validCountries(value: unknown, input: Input): value is string[] {
  return unique(value, input.eligible, 8) && value.length === Math.min(8, input.eligible.length);
}

export function selection(result: unknown, input: Input) {
  if (!record(result) || result.status !== "completed" || result.error || result.incomplete_details ||
      !Array.isArray(result.output)) return;
  const messages = result.output.filter(item => record(item) && item.type === "message");
  const [message] = messages;
  if (messages.length !== 1 || message.status !== "completed" || message.role !== "assistant" ||
      !Array.isArray(message.content) || message.content.length !== 1) return;
  const [part] = message.content;
  if (!record(part) || part.type !== "output_text" || typeof part.text !== "string" || part.text.length > 256) return;
  const parsed = JSON.parse(part.text);
  if (record(parsed) && only(parsed, ["countries"]) && validCountries(parsed.countries, input)) return parsed.countries;
}
