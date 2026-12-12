import { NextResponse } from "next/server";
import type { Session, User } from "@kenverse/db";
import { z } from "zod";
import { env } from "./env";
import { safeEqual } from "./crypto";
import { redis } from "./redis";
import { csrfTokenFor, loadSession, tokenFromCookieHeader } from "./session";

export class HttpError extends Error {
  constructor(
    public status: number,
    message: string,
    public code = "error",
  ) {
    super(message);
  }
}
export const notFound = (what = "Data"): HttpError => new HttpError(404, `${what} tidak ditemukan`, "not_found");

export function getIp(req: Request): string {
  const hops = env().TRUST_PROXY_HOPS;
  if (hops > 0) {
    const cf = req.headers.get("cf-connecting-ip");
    if (cf) return cf;
    const xff = req.headers.get("x-forwarded-for");
    if (xff) {
      const parts = xff.split(",").map((s) => s.trim());
      return parts[Math.max(0, parts.length - hops)] || "unknown";
    }
    const real = req.headers.get("x-real-ip");
    if (real) return real;
  }
  return "unknown";
}

export async function rateLimit(key: string, max: number, windowSec: number): Promise<void> {
  const r = redis();
  const k = `rl:${key}`;
  const n = await r.incr(k);
  if (n === 1) await r.expire(k, windowSec);
  if (n > max) {
    const ttl = await r.ttl(k);
    throw new HttpError(429, `Terlalu banyak permintaan. Coba lagi dalam ${Math.max(ttl, 1)} detik.`, "rate_limited");
  }
}

export interface Ctx<B> {
  req: Request;
  params: Record<string, string>;
  body: B;
  user: User | null;
  session: Session | null;
  ip: string;
}

interface Opts<S extends z.ZodTypeAny> {
  auth?: "none" | "user" | "admin";
  body?: S;
  /** batas per-IP untuk rute ini */
  limit?: { key: string; max: number; windowSec: number };
  /** rute dengan badan biner/non-JSON (mis. unggah file) */
  raw?: boolean;
  /** rute API v1: autentikasi lewat Bearer API key di handler (bukan cookie), jadi cek Origin/CSRF dilewati */
  apiAuth?: boolean;
}

const MUTATING = new Set(["POST", "PUT", "PATCH", "DELETE"]);
const MAX_JSON = 2 * 1024 * 1024;

export function route<S extends z.ZodTypeAny = z.ZodUndefined>(
  opts: Opts<S>,
  handler: (c: Ctx<z.infer<S>>) => Promise<unknown>,
) {
  return async (req: Request, ctx: { params: Record<string, string> }): Promise<Response> => {
    try {
      const ip = getIp(req);
      const mutating = MUTATING.has(req.method);
      const auth = opts.auth ?? "user";

      if (mutating) {
        // CSRF lapis 1: Origin harus sama dengan APP_URL (tanpa CORS: hanya same-origin).
        // Rute apiAuth memakai Bearer token, bukan cookie, sehingga tidak ada risiko CSRF.
        if (!opts.apiAuth && req.headers.get("origin") !== env().origin) {
          throw new HttpError(403, "Origin permintaan tidak valid", "bad_origin");
        }
        if (!opts.raw && opts.body && !(req.headers.get("content-type") ?? "").includes("application/json")) {
          throw new HttpError(415, "Content-Type harus application/json", "bad_content_type");
        }
      }
      if (opts.limit) await rateLimit(`${opts.limit.key}:${ip}`, opts.limit.max, opts.limit.windowSec);

      let user: User | null = null;
      let session: (Session & { user: User }) | null = null;
      if (auth !== "none") {
        session = await loadSession(tokenFromCookieHeader(req.headers.get("cookie")));
        if (!session) throw new HttpError(401, "Sesi berakhir. Silakan login kembali.", "unauthenticated");
        user = session.user;
        if (auth === "admin" && user.role !== "ADMIN") throw new HttpError(403, "Hanya admin yang boleh melakukan ini", "forbidden");
        if (mutating) {
          // CSRF lapis 2: token per sesi di header
          const given = req.headers.get("x-csrf-token") ?? "";
          if (!safeEqual(given, csrfTokenFor(session.csrfSecret))) {
            throw new HttpError(403, "Token CSRF tidak valid. Muat ulang halaman.", "bad_csrf");
          }
          await rateLimit(`mut:${user.id}`, 180, 60);
        }
      }

      let body: unknown = undefined;
      if (opts.body) {
        const text = await req.text();
        if (text.length > MAX_JSON) throw new HttpError(413, "Badan permintaan terlalu besar", "too_large");
        let json: unknown;
        try {
          json = text ? JSON.parse(text) : {};
        } catch {
          throw new HttpError(400, "JSON tidak valid", "bad_json");
        }
        const parsed = opts.body.safeParse(json);
        if (!parsed.success) {
          const i = parsed.error.issues[0];
          throw new HttpError(400, `${i.path.join(".") || "input"}: ${i.message}`, "validation");
        }
        body = parsed.data;
      }

      const out = await handler({ req, params: ctx?.params ?? {}, body: body as z.infer<S>, user, session, ip });
      const res = out instanceof Response ? out : NextResponse.json(out ?? { ok: true });
      res.headers.set("Cache-Control", "no-store");
      return res;
    } catch (e) {
      if (e instanceof HttpError) {
        return NextResponse.json({ error: { code: e.code, message: e.message } }, { status: e.status, headers: { "Cache-Control": "no-store" } });
      }
      console.error("[api]", req.method, new URL(req.url).pathname, e instanceof Error ? e.message : "error");
      return NextResponse.json({ error: { code: "internal", message: "Terjadi kesalahan pada server" } }, { status: 500 });
    }
  };
}

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export function uuid(v: string | undefined, what = "Data"): string {
  if (!v || !UUID_RE.test(v)) throw notFound(what);
  return v;
}

/** Terjemahkan error Prisma umum menjadi HttpError yang ramah. */
export function mapDbError(e: unknown): Error {
  const code = (e as { code?: string } | null)?.code;
  if (code === "P2002") return new HttpError(409, "Data dengan nilai tersebut sudah ada", "conflict");
  if (code === "P2025") return notFound();
  if (code === "P2003") return new HttpError(409, "Data masih dipakai oleh data lain", "in_use");
  return e instanceof Error ? e : new Error("db error");
}
