import { randomUUID, timingSafeEqual } from "node:crypto";
import {
  lstatSync, mkdirSync, readFileSync, realpathSync,
  renameSync, rmSync, writeFileSync,
} from "node:fs";
import { createServer } from "node:http";
import { join, sep } from "node:path";
import { isDeepStrictEqual } from "node:util";
import { snapshotVersion, validRecord, validSnapshot } from "./snapshot.mjs";

// All-time history takes 32 KB for 10 months of use. This leaves room for the 20 years the Mac can send.
const maxBytes = 1024 * 1024;
const publicDir = realpathSync(new URL("./public/", import.meta.url));
const assets = new Map([
  ["/", "index.html", "text/html"],
  ["/dashboard.css", "dashboard.css", "text/css"],
  ["/dashboard.mjs", "dashboard.mjs", "text/javascript"],
  ["/icon.svg", "icon.svg", "image/svg+xml"],
  ["/icons.svg", "icons.svg", "image/svg+xml"],
].map(([route, file, type]) => [route, { type, body: readFileSync(join(publicDir, file)) }]));

function privatePath(path) {
  const resolved = realpathSync(path);
  if (resolved === publicDir || resolved.startsWith(publicDir + sep)) throw new Error("Expected a private path");
  return resolved;
}

function credentials(env) {
  const upload = readFileSync(privatePath(env.TIDEMARK_UPLOAD_KEY_FILE), "utf8").trim();
  const password = readFileSync(privatePath(env.TIDEMARK_VIEW_PASSWORD_FILE), "utf8").trim();
  if (!/^[!-~]+$/.test(upload) || !password || password === upload || /[\r\n]/.test(password)) {
    throw new Error("Expected distinct nonempty dashboard credentials");
  }
  return {
    bearer: Buffer.from(upload),
    basic: Buffer.from(Buffer.from(`viewer:${password}`).toString("base64")),
  };
}

function authorized(request, scheme, expected) {
  const header = request.headers.authorization ?? "";
  if (header.slice(0, scheme.length + 1).toLowerCase() !== scheme + " ") return false;
  const token = Buffer.from(header.slice(scheme.length + 1));
  return token.length === expected.length && timingSafeEqual(token, expected);
}

function load(path) {
  const file = lstatSync(path, { throwIfNoEntry: false });
  if (!file) return null;
  if (!file.isFile() || (file.mode & 0o077) || file.size > 2 * maxBytes) throw new Error("Unsafe state file");
  const record = JSON.parse(readFileSync(path, "utf8"));
  // An upgrade starts empty; the next upload replaces the old record within minutes.
  if (record?.snapshot?.version < snapshotVersion) return null;
  if (!validRecord(record)) throw new Error("Invalid stored snapshot");
  return record;
}

function send(stream, message) {
  // A stalled reader can reconnect to the latest value; never queue a history.
  if (stream.writableNeedDrain) stream.destroy();
  else stream.write(message);
}

function dashboard(directory) {
  if (!directory?.trim()) throw new Error("Missing data directory");
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  const dir = privatePath(directory);
  const path = join(dir, "snapshot.json");
  let latest = load(path);
  let event = `data: ${JSON.stringify(latest)}\n\n`;
  const viewers = new Set();

  function broadcast(message) {
    for (const viewer of viewers) send(viewer, message);
  }

  function subscribe(response) {
    response.writeHead(200, { "Content-Type": "text/event-stream", "X-Accel-Buffering": "no" });
    viewers.add(response);
    response.once("close", () => viewers.delete(response));
    send(response, event);
  }

  // One writer per data directory. Keep comparison through replacement synchronous:
  // concurrent PUTs can finish reading in either order but cannot interleave commits.
  function accept(snapshot) {
    // A bad Mac clock must not lock out all subsequent uploads.
    if (!validSnapshot(snapshot) || Date.parse(snapshot.capturedAt) > Date.now() + 300_000) return 422;
    if (latest && Date.parse(snapshot.capturedAt) <= Date.parse(latest.snapshot.capturedAt)) {
      return isDeepStrictEqual(snapshot, latest.snapshot) ? 204 : 409;
    }

    const record = { receivedAt: new Date().toISOString(), snapshot };
    const json = JSON.stringify(record);
    const temp = join(dir, `.${randomUUID()}.tmp`);
    try {
      writeFileSync(temp, json, { flag: "wx", mode: 0o600, flush: true });
      renameSync(temp, path);
    } catch (error) {
      rmSync(temp, { force: true });
      throw error;
    }
    latest = record;
    event = `data: ${json}\n\n`;
    broadcast(event);
    return 204;
  }

  return { subscribe, accept, heartbeat: () => broadcast(": keepalive\n\n") };
}

function status(response, code) {
  response.writeHead(code).end();
}

function upload(request, response, accept) {
  const type = request.headers["content-type"]?.split(";", 1)[0].trim().toLowerCase();
  if (type !== "application/json") return status(response, 415);
  if (Number(request.headers["content-length"]) > maxBytes) return status(response, 413);

  const chunks = [];
  let size = 0;
  request.on("error", () => response.destroy());
  request.on("data", chunk => {
    if (size > maxBytes) return;
    size += chunk.length;
    if (size > maxBytes) {
      chunks.length = 0;
      return status(response, 413);
    }
    chunks.push(chunk);
  });
  request.on("end", () => {
    if (size > maxBytes) return;
    let snapshot;
    try {
      const body = chunks.length === 1 ? chunks[0] : Buffer.concat(chunks, size);
      snapshot = JSON.parse(body.toString("utf8"));
    } catch {
      return status(response, 400);
    }
    try {
      status(response, accept(snapshot));
    } catch {
      status(response, 500);
    }
  });
}

export function createDashboardServer(env = process.env) {
  const { basic, bearer } = credentials(env);
  const state = dashboard(env.TIDEMARK_DATA_DIR);
  const server = createServer((request, response) => {
    response.setHeader("Cache-Control", "no-store");
    response.setHeader("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'");
    response.setHeader("X-Content-Type-Options", "nosniff");
    response.setHeader("Referrer-Policy", "no-referrer");
    response.setHeader("Cross-Origin-Resource-Policy", "same-origin");

    if (request.method === "PUT" && request.url === "/v1/snapshot") {
      if (!authorized(request, "bearer", bearer)) {
        response.setHeader("WWW-Authenticate", "Bearer");
        return status(response, 401);
      }
      return upload(request, response, state.accept);
    }
    if (request.method !== "GET" && request.method !== "HEAD") return status(response, 404);
    if (!authorized(request, "basic", basic)) {
      response.setHeader("WWW-Authenticate", 'Basic realm="Tidemark", charset="UTF-8"');
      return status(response, 401);
    }
    if (request.method === "GET" && request.url === "/v1/events") return state.subscribe(response);
    const asset = assets.get(request.url);
    if (!asset) return status(response, 404);
    response.writeHead(200, { "Content-Type": `${asset.type}; charset=utf-8` }).end(asset.body);
  });
  const timer = setInterval(state.heartbeat, 20_000).unref();
  server.once("close", () => clearInterval(timer));
  return server;
}

// Node resolves symlinks in the module path, but not in the command line.
if (process.argv[1] && realpathSync(process.argv[1]) === import.meta.filename) {
  try {
    const port = Number(process.env.TIDEMARK_PORT ?? 8787);
    if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error("Invalid port");
    const server = createDashboardServer();
    server.on("error", () => {
      console.error("Tidemark could not listen on the configured address.");
      process.exitCode = 1;
    });
    server.listen(port, process.env.TIDEMARK_BIND || "127.0.0.1");
  } catch {
    // A JSON parser error can contain part of the private state file.
    console.error("Tidemark could not start. Check the configuration, credentials and state file.");
    process.exitCode = 1;
  }
}
