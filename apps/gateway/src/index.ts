// kenverse gateway: hub WebSocket antara daemon (node), browser (klien), dan Redis (RPC dari API).
import http from "node:http";
import type { IncomingMessage } from "node:http";
import type { Duplex } from "node:stream";
import { createHash, timingSafeEqual } from "node:crypto";
import { WebSocketServer, WebSocket } from "ws";
import { Redis } from "ioredis";
import pg from "pg";
import { jwtVerify } from "jose";

const need = (k: string): string => {
  const v = process.env[k];
  if (!v) throw new Error(`env ${k} wajib diisi`);
  return v;
};

const PORT = Number(process.env.PORT ?? 4000);
const APP_ORIGIN = new URL(need("APP_URL")).origin;
const JWT_KEY = new TextEncoder().encode(need("WS_JWT_SECRET"));
const TRUST_HOPS = Number(process.env.TRUST_PROXY_HOPS ?? 1);
const REDIS_URL = need("REDIS_URL");

const pool = new pg.Pool({ connectionString: need("DATABASE_URL"), max: 5 });
const redis = new Redis(REDIS_URL, { maxRetriesPerRequest: 3 });
const sub = new Redis(REDIS_URL);
redis.on("error", (e: Error) => log("redis error:", e.message));
sub.on("error", (e: Error) => log("redis(sub) error:", e.message));

// Log TIDAK PERNAH memuat token/Authorization.
function log(...a: unknown[]): void {
  console.log(new Date().toISOString(), ...a);
}

const STATUSES = new Set(["INSTALLING", "INSTALL_FAILED", "OFFLINE", "STARTING", "RUNNING", "STOPPING", "ERROR"]);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

interface NodeConn {
  id: string;
  name: string;
  ws: WebSocket;
  alive: boolean;
}
interface Room {
  nodeId: string;
  clients: Set<WebSocket>;
  buf: string[];
  hasHistory: boolean;
}
interface ClientMeta {
  serverId: string;
  needsHistory: boolean;
  alive: boolean;
}

const nodes = new Map<string, NodeConn>();
const rooms = new Map<string, Room>();
const clientMeta = new WeakMap<WebSocket, ClientMeta>();
const lastStatus = new Map<string, string>();
const ownerCache = new Map<string, { nodeId: string; exp: number }>();

function clientIp(req: IncomingMessage): string {
  if (TRUST_HOPS > 0) {
    const cf = req.headers["cf-connecting-ip"];
    if (typeof cf === "string" && cf) return cf;
    const xff = req.headers["x-forwarded-for"];
    if (typeof xff === "string" && xff) {
      const parts = xff.split(",").map((s) => s.trim());
      return parts[Math.max(0, parts.length - TRUST_HOPS)] ?? "unknown";
    }
  }
  return req.socket.remoteAddress ?? "unknown";
}

// Pembatas percobaan autentikasi node yang gagal (per IP)
const fails = new Map<string, { n: number; reset: number }>();
function tooManyFails(ip: string): boolean {
  const f = fails.get(ip);
  return !!f && f.reset > Date.now() && f.n >= 10;
}
function noteFail(ip: string): void {
  const now = Date.now();
  const f = fails.get(ip);
  if (!f || f.reset < now) fails.set(ip, { n: 1, reset: now + 60_000 });
  else f.n++;
}

function reject(socket: Duplex, code: number, msg: string): void {
  socket.write(`HTTP/1.1 ${code} ${msg}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
  socket.destroy();
}

function sendJson(ws: WebSocket, obj: unknown): void {
  if (ws.readyState !== WebSocket.OPEN) return;
  if (ws.bufferedAmount > 4 * 1024 * 1024) return; // klien lambat: buang
  ws.send(JSON.stringify(obj));
}

// ───────────── Node (daemon) ─────────────

async function authNode(req: IncomingMessage): Promise<{ id: string; name: string } | null> {
  const h = req.headers["authorization"];
  if (typeof h !== "string" || !h.startsWith("Bearer ")) return null;
  const token = h.slice(7).trim();
  const dot = token.indexOf(".");
  if (dot < 8 || dot > 64 || token.length > 200) return null;
  const tokenId = token.slice(0, dot);
  const secret = token.slice(dot + 1);
  if (!/^[A-Za-z0-9_-]+$/.test(tokenId)) return null;
  const r = await pool.query('SELECT id, name, "tokenHash" FROM "Node" WHERE "tokenId" = $1', [tokenId]);
  const row = r.rows[0] as { id: string; name: string; tokenHash: string } | undefined;
  const given = createHash("sha256").update(secret).digest();
  const want = Buffer.from(row?.tokenHash ?? "0".repeat(64), "hex");
  const ok = want.length === given.length && timingSafeEqual(given, want);
  return row && ok ? { id: row.id, name: row.name } : null;
}

async function setPresence(id: string): Promise<void> {
  await redis.set(`node:${id}:presence`, "1", "EX", 60).catch(() => undefined);
}

async function serverBelongsToNode(serverId: string, nodeId: string): Promise<boolean> {
  if (!UUID.test(serverId)) return false;
  const c = ownerCache.get(serverId);
  if (c && c.exp > Date.now()) return c.nodeId === nodeId;
  const r = await pool.query('SELECT "nodeId" FROM "Server" WHERE id = $1::uuid', [serverId]);
  const nid = (r.rows[0] as { nodeId: string } | undefined)?.nodeId;
  if (!nid) return false;
  ownerCache.set(serverId, { nodeId: nid, exp: Date.now() + 60_000 });
  return nid === nodeId;
}

async function audit(actor: string, action: string, serverId: string, meta: object): Promise<void> {
  await pool
    .query('INSERT INTO "AuditLog" ("actorLabel", action, "targetType", "targetId", metadata) VALUES ($1,$2,$3,$4,$5::jsonb)', [
      actor,
      action,
      "server",
      serverId,
      JSON.stringify(meta),
    ])
    .catch(() => undefined);
}

function broadcast(serverId: string, obj: unknown): void {
  const room = rooms.get(serverId);
  if (!room) return;
  for (const c of room.clients) sendJson(c, obj);
}

async function onNodeMessage(node: NodeConn, raw: string): Promise<void> {
  let f: { id?: string; type?: string; data?: any };
  try {
    f = JSON.parse(raw);
  } catch {
    return;
  }
  const d = f.data ?? {};
  switch (f.type) {
    case "res":
    case "err":
      if (typeof f.id === "string" && f.id.length <= 64) {
        await redis.publish(`rpc:reply:${f.id}`, JSON.stringify({ ok: f.type === "res", data: d }));
      }
      return;
    case "hello":
      await pool
        .query('UPDATE "Node" SET "lastSeenAt" = now(), "daemonVersion" = $2 WHERE id = $1::uuid', [node.id, String(d.version ?? "").slice(0, 32)])
        .catch(() => undefined);
      log(`node ${node.name} hello v${String(d.version ?? "?")}`);
      return;
    case "server.status": {
      const sid = String(d.serverId ?? "");
      const st = String(d.status ?? "");
      if (!STATUSES.has(st) || !(await serverBelongsToNode(sid, node.id))) return;
      lastStatus.set(sid, st);
      await pool.query('UPDATE "Server" SET status = $1::"ServerStatus", "updatedAt" = now() WHERE id = $2::uuid AND "nodeId" = $3::uuid', [st, sid, node.id]);
      broadcast(sid, { t: "status", d: st });
      return;
    }
    case "install.done": {
      const sid = String(d.serverId ?? "");
      if (!(await serverBelongsToNode(sid, node.id))) return;
      const ok = d.ok === true;
      await pool.query(
        `UPDATE "Server" SET status = $1::"ServerStatus", "installedAt" = CASE WHEN $4 THEN now() ELSE "installedAt" END, "updatedAt" = now()
         WHERE id = $2::uuid AND "nodeId" = $3::uuid`,
        [ok ? "OFFLINE" : "INSTALL_FAILED", sid, node.id, ok],
      );
      lastStatus.set(sid, ok ? "OFFLINE" : "INSTALL_FAILED");
      broadcast(sid, { t: "status", d: lastStatus.get(sid) });
      await audit(`node:${node.name}`, ok ? "server.install.done" : "server.install.failed", sid, {});
      return;
    }
    case "stats": {
      const sid = String(d.serverId ?? "");
      if (!(await serverBelongsToNode(sid, node.id))) return;
      const s = {
        cpu: Number(d.cpu) || 0,
        memBytes: Number(d.memBytes) || 0,
        memLimit: Number(d.memLimit) || 0,
        netRx: Number(d.netRx) || 0,
        netTx: Number(d.netTx) || 0,
        diskBytes: Number(d.diskBytes) || 0,
        ts: Date.now(),
      };
      await redis.set(`srv:${sid}:stats`, JSON.stringify(s), "EX", 45).catch(() => undefined);
      broadcast(sid, { t: "stats", d: s });
      return;
    }
    case "console.line": {
      const sid = String(d.serverId ?? "");
      const room = rooms.get(sid);
      if (!room || room.nodeId !== node.id) return;
      const line = String(d.line ?? "").slice(0, 8192);
      room.buf.push(line);
      if (room.buf.length > 500) room.buf.splice(0, room.buf.length - 500);
      broadcast(sid, { t: "line", d: line });
      return;
    }
    case "console.history": {
      const sid = String(d.serverId ?? "");
      const room = rooms.get(sid);
      if (!room || room.nodeId !== node.id || !Array.isArray(d.lines)) return;
      room.buf = (d.lines as unknown[]).slice(-500).map((l) => String(l).slice(0, 8192));
      room.hasHistory = true;
      for (const c of room.clients) {
        const m = clientMeta.get(c);
        if (m?.needsHistory) {
          m.needsHistory = false;
          sendJson(c, { t: "history", d: room.buf });
        }
      }
      return;
    }
    default:
      return;
  }
}

function onNodeConnect(node: { id: string; name: string }, ws: WebSocket): void {
  const old = nodes.get(node.id);
  if (old) old.ws.close(4000, "digantikan koneksi baru");
  const conn: NodeConn = { ...node, ws, alive: true };
  nodes.set(node.id, conn);
  void setPresence(node.id);
  log(`node ${node.name} terhubung`);
  // minta ulang langganan console untuk room yang sudah ada
  for (const [sid, room] of rooms) {
    if (room.nodeId === node.id) {
      room.hasHistory = false;
      ws.send(JSON.stringify({ type: "console.subscribe", data: { serverId: sid } }));
    }
  }
  const presenceTimer = setInterval(() => void setPresence(node.id), 20_000);
  const pingTimer = setInterval(() => {
    if (!conn.alive) return ws.terminate();
    conn.alive = false;
    ws.ping();
  }, 25_000);
  ws.on("pong", () => {
    conn.alive = true;
    void setPresence(node.id);
  });
  ws.on("message", (data: Buffer) => {
    conn.alive = true;
    onNodeMessage(conn, data.toString("utf8")).catch((e: Error) => log("node msg error:", e.message));
  });
  ws.on("close", () => {
    clearInterval(presenceTimer);
    clearInterval(pingTimer);
    if (nodes.get(node.id) === conn) {
      nodes.delete(node.id);
      void redis.del(`node:${node.id}:presence`).catch(() => undefined);
    }
    log(`node ${node.name} terputus`);
  });
  ws.on("error", () => undefined);
}

// ───────────── Klien (browser) ─────────────

function onClientConnect(ws: WebSocket, serverId: string, nodeId: string): void {
  let room = rooms.get(serverId);
  const created = !room;
  if (!room) {
    room = { nodeId, clients: new Set(), buf: [], hasHistory: false };
    rooms.set(serverId, room);
  }
  if (room.clients.size >= 20) {
    ws.close(4429, "terlalu banyak koneksi");
    return;
  }
  room.clients.add(ws);
  const meta: ClientMeta = { serverId, needsHistory: true, alive: true };
  clientMeta.set(ws, meta);
  sendJson(ws, { t: "hello", status: lastStatus.get(serverId) ?? null, nodeOnline: nodes.has(nodeId) });
  if (room.hasHistory) {
    meta.needsHistory = false;
    sendJson(ws, { t: "history", d: room.buf });
  } else if (created || room.clients.size === 1) {
    nodes.get(nodeId)?.ws.send(JSON.stringify({ type: "console.subscribe", data: { serverId } }));
  }
  const timer = setInterval(() => {
    if (!meta.alive) return ws.terminate();
    meta.alive = false;
    ws.ping();
  }, 30_000);
  ws.on("pong", () => {
    meta.alive = true;
  });
  ws.on("message", () => {
    meta.alive = true; // klien hanya baca; pesan masuk diabaikan
  });
  ws.on("close", () => {
    clearInterval(timer);
    const r = rooms.get(serverId);
    if (!r) return;
    r.clients.delete(ws);
    if (r.clients.size === 0) {
      rooms.delete(serverId);
      nodes.get(r.nodeId)?.ws.send(JSON.stringify({ type: "console.unsubscribe", data: { serverId } }));
    }
  });
  ws.on("error", () => undefined);
}

// ───────────── RPC dari API (Redis) ─────────────

sub.on("pmessage", (_pattern: string, channel: string, message: string) => {
  const nodeId = channel.slice("rpc:node:".length);
  let req: { requestId?: string; type?: string; data?: unknown };
  try {
    req = JSON.parse(message);
  } catch {
    return;
  }
  if (typeof req.requestId !== "string" || typeof req.type !== "string") return;
  const conn = nodes.get(nodeId);
  if (!conn || conn.ws.readyState !== WebSocket.OPEN) {
    void redis.publish(`rpc:reply:${req.requestId}`, JSON.stringify({ ok: false, data: { message: "Node sedang offline" } }));
    return;
  }
  conn.ws.send(JSON.stringify({ id: req.requestId, type: req.type, data: req.data }));
});
void sub.psubscribe("rpc:node:*");

// ───────────── HTTP + upgrade ─────────────

const server = http.createServer((req, res) => {
  if (req.url === "/healthz") {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ ok: true, nodes: nodes.size, rooms: rooms.size }));
    return;
  }
  res.writeHead(404);
  res.end();
});

const wssNode = new WebSocketServer({ noServer: true, maxPayload: 16 * 1024 * 1024 });
const wssClient = new WebSocketServer({ noServer: true, maxPayload: 64 * 1024 });

server.on("upgrade", (req: IncomingMessage, socket: Duplex, head: Buffer) => {
  void (async () => {
    try {
      const url = new URL(req.url ?? "/", "http://gateway");
      if (url.pathname === "/ws/node") {
        const ip = clientIp(req);
        if (tooManyFails(ip)) return reject(socket, 429, "Too Many Requests");
        const node = await authNode(req);
        if (!node) {
          noteFail(ip);
          return reject(socket, 401, "Unauthorized");
        }
        wssNode.handleUpgrade(req, socket, head, (ws: WebSocket) => onNodeConnect(node, ws));
        return;
      }
      if (url.pathname === "/ws/client") {
        if (req.headers.origin !== APP_ORIGIN) return reject(socket, 403, "Forbidden");
        const token = url.searchParams.get("token") ?? "";
        const { payload } = await jwtVerify(token, JWT_KEY, { algorithms: ["HS256"] });
        const sid = String(payload.sid ?? "");
        const nid = String(payload.nid ?? "");
        if (!UUID.test(sid) || !UUID.test(nid)) return reject(socket, 403, "Forbidden");
        wssClient.handleUpgrade(req, socket, head, (ws: WebSocket) => onClientConnect(ws, sid, nid));
        return;
      }
      reject(socket, 404, "Not Found");
    } catch {
      reject(socket, 401, "Unauthorized");
    }
  })();
});

server.listen(PORT, "0.0.0.0", () => log(`gateway mendengarkan di :${PORT}`));

for (const sig of ["SIGTERM", "SIGINT"] as const) {
  process.on(sig, () => {
    log("menutup gateway...");
    server.close();
    void redis.quit();
    void sub.quit();
    void pool.end().finally(() => process.exit(0));
  });
}
