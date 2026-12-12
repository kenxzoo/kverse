import { randomUUID } from "node:crypto";
import { Redis } from "ioredis";
import { mapNodeError } from "./errors";
import { env } from "./env";
import { HttpError } from "./http";
import { redis } from "./redis";

interface Pending {
  resolve: (v: unknown) => void;
  reject: (e: Error) => void;
  timer: ReturnType<typeof setTimeout>;
}

const g = globalThis as unknown as { __kvRpc?: { pending: Map<string, Pending>; ready: Promise<void> } };

function state() {
  if (!g.__kvRpc) {
    const pending = new Map<string, Pending>();
    const sub = new Redis(env().REDIS_URL);
    sub.on("error", (e: Error) => console.error("[rpc-sub]", e.message));
    sub.on("pmessage", (_p: string, channel: string, msg: string) => {
      const id = channel.slice("rpc:reply:".length);
      const p = pending.get(id);
      if (!p) return;
      pending.delete(id);
      clearTimeout(p.timer);
      try {
        const r = JSON.parse(msg) as { ok: boolean; data: { message?: string; code?: string } };
        if (r.ok) p.resolve(r.data);
        else {
          const m = mapNodeError(r.data?.code);
          p.reject(new HttpError(m.status, m.message, m.code));
        }
      } catch {
        p.reject(new HttpError(502, "Balasan node tidak valid", "node_error"));
      }
    });
    g.__kvRpc = { pending, ready: sub.psubscribe("rpc:reply:*").then(() => undefined) };
  }
  return g.__kvRpc;
}

export async function isNodeOnline(nodeId: string): Promise<boolean> {
  return (await redis().exists(`node:${nodeId}:presence`)) === 1;
}

/** Kirim permintaan ke daemon lewat gateway (Redis). */
export async function rpc<T = any>(nodeId: string, type: string, data: unknown, timeoutMs = 15000): Promise<T> {
  if (!(await isNodeOnline(nodeId))) throw new HttpError(503, "Node sedang offline", "node_offline");
  const st = state();
  await st.ready;
  const requestId = randomUUID();
  return new Promise<T>((resolve, reject) => {
    const timer = setTimeout(() => {
      st.pending.delete(requestId);
      reject(new HttpError(504, "Node tidak merespons (timeout)", "node_timeout"));
    }, timeoutMs);
    st.pending.set(requestId, { resolve: resolve as (v: unknown) => void, reject, timer });
    redis()
      .publish(`rpc:node:${nodeId}`, JSON.stringify({ requestId, type, data }))
      .then((n) => {
        if (n === 0) {
          clearTimeout(timer);
          st.pending.delete(requestId);
          reject(new HttpError(503, "Gateway tidak aktif", "gateway_down"));
        }
      })
      .catch((e: Error) => {
        clearTimeout(timer);
        st.pending.delete(requestId);
        reject(e);
      });
  });
}
