// This is a wire allowlist, not the provider's response schema. In particular,
// new labels and account details must never become publishable by default. (docs-ai 014)
const services = new Set(["claude", "codex", "gemini"]);
const tiers = new Set([
  "free", "go", "plus", "pro", "prolite", "max", "team", "business", "enterprise", "edu",
]);
const kinds = new Set([
  "five_hour", "seven_day", "30_day", "seven_day_opus", "seven_day_sonnet", "seven_day_fable",
  "five_hour_gemini", "seven_day_gemini", "five_hour_3p", "seven_day_3p", "primary", "secondary",
]);

function only(value, keys) {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    && Object.keys(value).every(key => keys.includes(key));
}

function timestamp(value) {
  if (typeof value !== "string" || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{3})?Z$/.test(value)) return false;
  const time = Date.parse(value);
  return Number.isFinite(time) && new Date(time).toISOString().slice(0, 19) === value.slice(0, 19);
}

function quota(window) {
  return only(window, ["kind", "observedAt", "usedPercent", "resetsAt"])
    && (kinds.has(window.kind) || (typeof window.kind === "string" && /^window_[1-9]\d{0,8}$/.test(window.kind)))
    && timestamp(window.observedAt)
    && (window.resetsAt === undefined || timestamp(window.resetsAt))
    && (window.usedPercent === undefined || (typeof window.usedPercent === "number"
      && window.usedPercent >= 0 && window.usedPercent <= 100));
}

function plans(values) {
  if (!Array.isArray(values)) return false;
  const counts = { claude: 0, codex: 0, gemini: 0 };
  return values.every(plan => only(plan, ["service", "number", "tier", "windows"])
    && services.has(plan.service) && plan.number === ++counts[plan.service]
    && (plan.tier === undefined || tiers.has(plan.tier))
    && Array.isArray(plan.windows) && plan.windows.every(quota));
}

function count(value) {
  return Number.isSafeInteger(value) && value >= 0;
}

function history(days) {
  if (!Array.isArray(days) || days.length !== 30) return false;
  let previous;
  for (const day of days) {
    if (!only(day, ["date", "input", "output", "cacheWrite", "cacheRead"])
      || !count(day.input) || !count(day.output) || !count(day.cacheWrite) || !count(day.cacheRead)
      || typeof day.date !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(day.date)) return false;
    // Treat Mac calendar labels as UTC midnights only for checking adjacency across DST.
    const time = Date.parse(day.date);
    if (!Number.isFinite(time) || new Date(time).toISOString().slice(0, 10) !== day.date
      || (previous !== undefined && time - previous !== 86_400_000)) return false;
    previous = time;
  }
  return true;
}

export function validSnapshot(value) {
  return only(value, ["version", "capturedAt", "intervalSeconds", "plans", "days"])
    && value.version === 1 && timestamp(value.capturedAt) && value.intervalSeconds === 300
    && plans(value.plans) && (value.days === undefined || history(value.days));
}

export function validRecord(value) {
  return only(value, ["receivedAt", "snapshot"]) && timestamp(value.receivedAt) && validSnapshot(value.snapshot);
}
