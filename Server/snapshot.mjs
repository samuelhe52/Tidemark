// This is a wire allowlist, not the provider's response schema. In particular, account
// details must never become publishable by default. App types and model names are the only
// free-form text. (docs-ai 014.002)
export const snapshotVersion = 2;
const services = new Set(["claude", "codex", "gemini"]);
const tiers = new Set([
  "free", "go", "plus", "pro", "prolite", "max", "team", "business", "enterprise", "edu",
]);
const ranges = ["today", "24h", "7d", "14d", "30d", "all"];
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
  return only(window, ["kind", "observedAt", "usedPercent", "resetsAt", "durationSeconds", "forecast"])
    && (kinds.has(window.kind) || (typeof window.kind === "string" && /^window_[1-9]\d{0,8}$/.test(window.kind)))
    && timestamp(window.observedAt)
    && (window.resetsAt === undefined || timestamp(window.resetsAt))
    && (window.usedPercent === undefined || (typeof window.usedPercent === "number"
      && window.usedPercent >= 0 && window.usedPercent <= 100))
    && (window.durationSeconds === undefined || (count(window.durationSeconds) && window.durationSeconds > 0))
    && (window.forecast === undefined || forecast(window.forecast));
}

function forecast(value) {
  return only(value, ["pace", "runsOutAt"]) && (value.pace === "fast" || value.pace === "rapid")
    && timestamp(value.runsOutAt);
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

// [label, requests, cost, input, output, cacheWrite, cacheRead]
function row(value) {
  return Array.isArray(value) && value.length === 7
    && typeof value[0] === "string" && value[0].length <= 400
    && typeof value[2] === "number" && value[2] >= 0
    && value.every((item, index) => index === 0 || index === 2 || count(item));
}

// A Mac wall-clock date, with a time for hours. An hour repeats when daylight saving time ends.
function buckets(values) {
  if (!Array.isArray(values) || !values.length || !values.every(row)) return false;
  let previous = "";
  return values.every(([start]) => {
    if (!/^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2})?$/.test(start) || start < previous) return false;
    previous = start;
    const time = new Date(start.length === 10 ? start : `${start}Z`);
    return Number.isFinite(time.getTime()) && time.toISOString().startsWith(start);
  });
}

function history(value) {
  return only(value, ["latestRecordAt", "ranges"])
    && (value.latestRecordAt === undefined || timestamp(value.latestRecordAt))
    && only(value.ranges, ranges)
    && ranges.every(name => {
      const range = value.ranges[name];
      return only(range, ["buckets", "apps", "models", "days"]) && buckets(range.buckets)
        && [range.apps, range.models].every(groups => Array.isArray(groups) && groups.every(row))
        && (name === "all" ? buckets(range.days) : range.days === undefined);
    });
}

export function validSnapshot(value) {
  return only(value, ["version", "capturedAt", "intervalSeconds", "plans", "history"])
    && value.version === snapshotVersion && timestamp(value.capturedAt) && value.intervalSeconds === 300
    && plans(value.plans) && (value.history === undefined || history(value.history));
}

export function validRecord(value) {
  return only(value, ["receivedAt", "snapshot"]) && timestamp(value.receivedAt) && validSnapshot(value.snapshot);
}
