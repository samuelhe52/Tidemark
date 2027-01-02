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
    && Number.isFinite(value[2]) && value[2] >= 0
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

// Each changed series is the new order, mixing literal rows with [start, count]
// runs from the acknowledged series. A repeated hour or model name isn't an ID.
// No base row may be copied twice: a tiny patch must not amplify a large history.
function expandRows(changes, base) {
  if (!Array.isArray(changes)) return null;
  const used = new Uint8Array(base.length);
  const result = [];
  for (const item of changes) {
    if (row(item)) {
      result.push(item);
      continue;
    }
    if (!Array.isArray(item) || item.length !== 2) return null;
    const [start, length] = item;
    if (!count(start) || !count(length) || !length || start + length > base.length) return null;
    for (let i = start; i < start + length; i++) {
      if (used[i]) return null;
      used[i] = 1;
      result.push(base[i]);
    }
  }
  return result;
}

// Only ranges are incremental. Missing history clears it; when it returns, the
// client supplies every series. Always validate the resulting full snapshot.
export function expandPatch(patch, base) {
  if (!base.history || patch?.history === undefined) return patch;
  const changes = patch.history?.ranges;
  if (!only(changes, ranges)) return null;
  const next = { ...base.history.ranges };
  for (const [name, series] of Object.entries(changes)) {
    const previous = base.history.ranges[name];
    if (!only(series, Object.keys(previous))) return null;
    next[name] = { ...previous };
    for (const [key, items] of Object.entries(series)) {
      const rows = expandRows(items, previous[key]);
      if (!rows) return null;
      next[name][key] = rows;
    }
  }
  return { ...patch, history: { ...patch.history, ranges: next } };
}

export function validSnapshot(value) {
  return only(value, ["version", "capturedAt", "intervalSeconds", "plans", "history"])
    && value.version === snapshotVersion && timestamp(value.capturedAt) && value.intervalSeconds === 300
    && plans(value.plans) && (value.history === undefined || history(value.history));
}

export function validRecord(value) {
  return only(value, ["receivedAt", "snapshot"]) && timestamp(value.receivedAt) && validSnapshot(value.snapshot);
}
