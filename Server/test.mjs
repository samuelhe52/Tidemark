import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { once } from "node:events";
import { mkdtempSync, rmSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";
import { gzipSync } from "node:zlib";
import { createDashboardServer } from "./tidemark.mjs";

function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), "tidemark-"));
  const env = {
    TIDEMARK_DATA_DIR: join(dir, "data"),
    TIDEMARK_UPLOAD_KEY_FILE: join(dir, "upload"),
    TIDEMARK_VIEW_PASSWORD_FILE: join(dir, "password"),
  };
  const key = randomUUID();
  const password = randomUUID();
  writeFileSync(env.TIDEMARK_UPLOAD_KEY_FILE, `${key}\n`);
  writeFileSync(env.TIDEMARK_VIEW_PASSWORD_FILE, `${password}\n`);
  const basic = `Basic ${Buffer.from(`viewer:${password}`).toString("base64")}`;
  const bearer = `Bearer ${key}`;
  let server, origin;
  async function stop() {
    if (!server?.listening) return;
    const closed = once(server, "close");
    server.close();
    server.closeAllConnections();
    await closed;
  }
  t.after(async () => {
    await stop();
    rmSync(dir, { recursive: true, force: true });
  });
  async function start() {
    server = createDashboardServer(env);
    server.listen(0, "127.0.0.1");
    await once(server, "listening");
    origin = `http://127.0.0.1:${server.address().port}`;
  }
  function get(path, authorization = basic) {
    return fetch(origin + path, { headers: authorization ? { authorization } : {}, signal: AbortSignal.timeout(5000) });
  }
  async function put(value, authorization = bearer) {
    const response = await fetch(origin + "/v1/snapshot", {
      method: "PUT", headers: { authorization, "content-type": "application/json" }, body: JSON.stringify(value).replaceAll('"overflow"', "1e999"),  // Parses as Infinity.
    });
    return response.status;
  }
  function upload(method, value, headers = {}) {
    return fetch(origin + "/v1/snapshot", {
      method, headers: { authorization: bearer, "content-type": "application/json", "content-encoding": "gzip", ...headers },
      body: Buffer.isBuffer(value) ? value : gzipSync(JSON.stringify(value)),
    });
  }
  return { env, start, stop, get, put, upload, bearer, basic };
}

const capturedAt = "2026-01-30T15:00:00Z";
const snapshot = { version: 2, intervalSeconds: 300, capturedAt, plans: [] };
const quota = {
  kind: "five_hour", observedAt: capturedAt, usedPercent: 42.5, durationSeconds: 18000,
  forecast: { pace: "rapid", runsOutAt: "2026-01-30T17:00:00Z" },
};
const plan = { service: "claude", number: 1, tier: "pro", windows: [quota] };
const row = label => [label, 3, 0.1234, 100, 20, 0, 600];
const range = { buckets: [row("2026-01-29"), row("2026-01-30")], apps: [row("codex")], models: [row("GPT-5.5")] };
const hours = { ...range, buckets: [row("2026-01-30T01:00"), row("2026-01-30T01:00")] };
const history = {
  latestRecordAt: capturedAt,
  ranges: { today: hours, "24h": hours, "7d": range, "14d": range, "30d": range, all: { ...range, days: range.buckets } },
};
const full = { ...snapshot, plans: [plan], history };

test("fails closed without separate credentials, a data directory and valid private state", async t => {
  const { env, start, stop } = fixture(t);
  assert.throws(() => createDashboardServer({ ...env, TIDEMARK_DATA_DIR: "" }));
  assert.throws(() => createDashboardServer({ ...env, TIDEMARK_UPLOAD_KEY_FILE: undefined }));
  assert.throws(() => createDashboardServer({ ...env, TIDEMARK_UPLOAD_KEY_FILE: env.TIDEMARK_VIEW_PASSWORD_FILE }));
  await start();
  await stop();
  const invalid = { receivedAt: capturedAt, snapshot: { ...snapshot, requests: [] } };
  writeFileSync(join(env.TIDEMARK_DATA_DIR, "snapshot.json"), JSON.stringify(invalid), { mode: 0o600 });
  assert.throws(() => createDashboardServer(env));
  // A record from an older version must not stop an upgraded server from starting.
  const older = { receivedAt: capturedAt, snapshot: { version: 1 } };
  writeFileSync(join(env.TIDEMARK_DATA_DIR, "snapshot.json"), JSON.stringify(older), { mode: 0o600 });
  await start();
  await stop();
  writeFileSync(env.TIDEMARK_VIEW_PASSWORD_FILE, "\n");
  assert.throws(() => createDashboardServer({ ...env, TIDEMARK_DATA_DIR: join(env.TIDEMARK_DATA_DIR, "empty") }));
});

test("runs from a symlinked release directory", t => {
  const dir = mkdtempSync(join(tmpdir(), "tidemark-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  symlinkSync(import.meta.dirname, join(dir, "current"));
  // Without credentials it must fail loudly, not exit as if it had nothing to do.
  const run = spawnSync(process.execPath, [join(dir, "current", "tidemark.mjs")], { env: {}, encoding: "utf8" });
  assert.match(run.stderr, /could not start/);
  assert.equal(run.status, 1);
});

test("all reads require the viewer password and only bearer can replace the snapshot", async t => {
  const { get, put, start, basic, bearer } = fixture(t);
  await start();
  for (const path of ["/", "/dashboard.mjs", "/dashboard.css", "/icon.svg", "/icons.svg", "/v1/events"]) {
    const denied = await get(path, null);
    assert.equal(denied.status, 401);
    assert.match(denied.headers.get("www-authenticate"), /^Basic /);
    assert.equal((await get(path, bearer)).status, 401);
    if (path === "/v1/events") continue;
    const asset = await get(path);
    assert.equal(asset.status, 200);
    assert.equal(asset.headers.get("cache-control"), "no-store");
    assert.match(asset.headers.get("content-security-policy"), /default-src 'none'/);
    await asset.body.cancel();
  }
  assert.equal(await put(snapshot, basic), 401);
  assert.equal(await put(snapshot, `Bearer ${randomUUID()}`), 401);
  assert.equal(await put(snapshot), 204);
  for (const path of ["/snapshot.json", "/v1/snapshot", "/tidemark.mjs"]) assert.equal((await get(path)).status, 404);
});

test("bounds uploads and rejects extra fields and invalid nested data before storing anything", async t => {
  const { start, put } = fixture(t);
  await start();
  assert.equal(await put({ ...snapshot, text: "x".repeat(1024 * 1024) }), 413);
  const week = changes => ({ history: { ...history, ranges: { ...history.ranges, "7d": { ...range, ...changes } } } });
  for (const changes of [
    { requests: [] }, { capturedAt: "2026-02-30T00:00:00Z" }, { capturedAt: "2099-01-01T00:00:00Z" },
    { history: null }, { history: { ...history, ranges: { today: hours } } },
    week({ requests: [] }), week({ buckets: [] }), week({ buckets: range.buckets.toReversed() }),
    week({ buckets: [row("2026-02-30")] }), week({ models: [[...row("GPT-5.5"), "private"]] }),
    week({ apps: [row("codex").with(6, -1)] }), week({ apps: [row("codex").with(2, "overflow")] }), { plans: [{ ...plan, email: "private" }] },
    { plans: [{ ...plan, tier: "private" }] }, { plans: [plan, plan] },
    { plans: [{ ...plan, windows: [{ ...quota, label: "private" }] }] },
    { plans: [{ ...plan, windows: [{ ...quota, kind: "window_0" }] }] },
    { plans: [{ ...plan, windows: [{ ...quota, usedPercent: 101 }] }] },
    { plans: [{ ...plan, windows: [{ ...quota, forecast: { ...quota.forecast, email: "private" } }] }] },
  ]) assert.equal(await put({ ...full, ...changes }), 422);
  assert.equal(await put(full), 204);
});

async function* events(response) {
  assert.equal(response.headers.get("content-type"), "text/event-stream");
  let buffer = "";
  for await (const chunk of response.body.pipeThrough(new TextDecoderStream())) {
    buffer += chunk;
    let end;
    while ((end = buffer.indexOf("\n\n")) !== -1) {
      const frame = buffer.slice(0, end);
      buffer = buffer.slice(end + 2);
      if (frame.startsWith("data: ")) yield JSON.parse(frame.slice(6));
    }
  }
}

test("conditional uploads restore ordered rows across restart and recover after a lost acknowledgement", async t => {
  const { start, stop, get, upload, basic } = fixture(t);
  await start();
  const corrected = row("2026-01-29").with(3, 99);
  const changedHour = hours.buckets[1].with(3, 81);
  const patch = {
    ...snapshot, capturedAt: "2026-01-30T15:05:00Z",
    history: { ranges: {
      today: { buckets: [[0, 1], changedHour] },
      all: { days: [corrected, [1, 1]], apps: [], models: [row("New"), [0, 1]] },
    } },
  };
  assert.equal((await upload("PATCH", patch, { authorization: basic })).status, 401);
  assert.equal((await upload("PATCH", patch, { "if-match": '"missing"' })).status, 412);
  const first = await upload("PUT", full);
  assert.equal(first.status, 204);
  const tag = first.headers.get("etag");
  assert.equal(tag, `"${createHash("sha256").update(JSON.stringify(full)).digest("hex")}"`);
  await stop();
  await start();
  const stream = events(await get("/v1/events"));
  assert.deepEqual((await stream.next()).value.snapshot, full);
  assert.equal((await upload("PATCH", patch)).status, 412);
  const match = { "if-match": tag };
  assert.equal((await upload("PATCH", { ...patch, capturedAt }, match)).status, 409);
  const updated = await upload("PATCH", patch, match);
  assert.equal(updated.status, 204);
  const next = updated.headers.get("etag");
  assert.ok(next && next !== tag);
  const expected = {
    ...patch, history: { ranges: {
      ...history.ranges, today: { ...hours, buckets: [hours.buckets[0], changedHour] },
      all: { ...range, days: [corrected, range.buckets[1]], apps: [], models: [row("New"), ...range.models] },
    } },
  };
  assert.deepEqual((await stream.next()).value.snapshot, expected);
  assert.equal((await upload("PATCH", patch, match)).status, 412);
  const replay = await upload("PUT", expected);
  assert.equal(replay.status, 204);
  assert.equal(replay.headers.get("etag"), next);
  assert.equal((await upload("PUT", full)).status, 409);
  const missing = { ...snapshot, capturedAt: "2026-01-30T15:10:00Z" };
  const cleared = await upload("PATCH", missing, { "if-match": next });
  assert.equal(cleared.status, 204);
  assert.deepEqual((await stream.next()).value.snapshot, missing);
  const restored = { ...full, capturedAt: "2026-01-30T15:15:00Z" };
  assert.equal((await upload("PATCH", restored, { "if-match": cleared.headers.get("etag") })).status, 204);
  assert.deepEqual((await stream.next()).value.snapshot, restored);
  await stream.return();
});

test("bounds gzip and reconstructed history and rejects malformed patches without changing the base", async t => {
  const { start, upload } = fixture(t);
  await start();
  assert.equal((await upload("PUT", Buffer.from("not gzip"))).status, 400);
  assert.equal((await upload("PUT", full, { "content-encoding": "br" })).status, 415);
  const large = Array(1500).fill(row("x".repeat(400)));
  const largeHistory = { ...history, ranges: { ...history.ranges, today: { ...hours, models: large } } };
  assert.equal((await upload("PUT", { ...full, history: largeHistory, extra: large })).status, 413);
  const base = await upload("PUT", { ...full, history: largeHistory });
  assert.equal(base.status, 204);
  const match = { "if-match": base.headers.get("etag") };
  const send = ranges => upload("PATCH", { ...snapshot, capturedAt: "2026-01-30T15:05:00Z", history: { ranges } }, match);
  for (const ranges of [
    { unknown: {} }, { today: { days: [] } }, { all: { accounts: [] } }, { all: { days: [] } },
    { all: { days: [[-1, 1]] } }, { all: { days: [[0, 3]] } }, { all: { days: [[0, 2], [1, 1]] } },
    { all: { days: [[1, 1], [0, 1]] } }, { today: { apps: [[...row("app"), "private"]] } },
  ]) assert.equal((await send(ranges)).status, 422);
  assert.equal((await send({ all: { models: large } })).status, 413);
  assert.equal((await send({})).status, 204);
});

test("streams only committed changes and preserves the latest record across restart", async t => {
  const { start, stop, env, get, put } = fixture(t);
  await start();
  const stream = events(await get("/v1/events"));
  assert.equal((await stream.next()).value, null);
  assert.equal(await put(full), 204);
  assert.deepEqual((await stream.next()).value.snapshot, full);
  assert.equal(await put(full), 204);
  assert.equal(await put(snapshot), 409);
  const next = { ...snapshot, capturedAt: "2026-01-30T15:05:00.123Z" };
  assert.equal(await put(next), 204);
  const latest = (await stream.next()).value;
  assert.deepEqual(latest.snapshot, next);
  assert.equal(await put(full), 409);
  await stream.return();
  await stop();
  assert.equal(statSync(join(env.TIDEMARK_DATA_DIR, "snapshot.json")).mode & 0o777, 0o600);
  await start();
  assert.equal(await put(full), 409);
  assert.equal(await put(next), 204);
  const resumed = events(await get("/v1/events"));
  assert.deepEqual((await resumed.next()).value, latest);
  await resumed.return();
});
