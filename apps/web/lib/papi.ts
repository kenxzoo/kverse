import { ZodError } from "zod";
import { Prisma, type ApiKey, type User } from "@kenverse/db";
import { authenticateApiKey } from "./apikeys";
import type { KeyKind, Need } from "./apikey-core";
import { HttpError, getIp, mapDbError, rateLimit } from "./http";
import { clientState, pageMeta, papiErrorFor, parsePagination } from "./papi-core";

// Lapisan bersama API kompatibel Pterodactyl: envelope JSON, format error, autentikasi key, dan serializer.
// Rute konkret ada di papi-application.ts (PLTA, /api/application) dan papi-client.ts (PLTC, /api/client).

/** Error yang dikirim apa adanya dalam format Pterodactyl. */
export class PErr extends Error {
  constructor(
    public status: number,
    public code: string,
    detail: string,
  ) {
    super(detail);
  }
}
export const vErr = (detail: string): PErr => new PErr(422, "ValidationException", detail);
export const nfErr = (): PErr => new PErr(404, "NotFoundHttpException", "The requested resource does not exist on the system.");

const NO_STORE = { "Cache-Control": "no-store" };
const MAX_BODY = 64 * 1024;

function errorResponse(status: number, code: string, detail: string): Response {
  return Response.json({ errors: [{ code, status: String(status), detail }] }, { status, headers: NO_STORE });
}

function toErrorResponse(e: unknown, req: Request): Response {
  if (e instanceof PErr) return errorResponse(e.status, e.code, e.message);
  if (e instanceof HttpError) {
    const m = papiErrorFor(e.status);
    // teks 429 sama dengan Pterodactyl; teks lain dari HttpError dipakai apa adanya
    return errorResponse(m.status, m.code, e.status === 429 ? "Too many requests" : e.message);
  }
  if (e instanceof ZodError) {
    const i = e.issues[0];
    return errorResponse(422, "ValidationException", `${i.path.join(".") || "input"}: ${i.message}`);
  }
  const mapped = mapDbError(e);
  if (mapped !== e) return toErrorResponse(mapped, req);
  console.error("[papi]", req.method, new URL(req.url).pathname, e instanceof Error ? e.message : "error");
  return errorResponse(500, "ServerErrorException", "Terjadi kesalahan pada server.");
}

export interface PCtx {
  req: Request;
  user: User;
  key: ApiKey;
  ip: string;
  m: RegExpExecArray;
}

export interface PRoute {
  method: "GET" | "POST" | "DELETE";
  /** dicocokkan terhadap path setelah /api/application atau /api/client, tanpa garis miring di ujung */
  re: RegExp;
  kind: KeyKind;
  resource: string;
  need: Need;
  run: (c: PCtx) => Promise<Response>;
}

/** Titik masuk untuk route.ts: cocokkan path, cek metode, autentikasi key, lalu jalankan handler. */
export async function papiHandle(req: Request, scope: "application" | "client", routes: PRoute[]): Promise<Response> {
  try {
    const ip = getIp(req);
    await rateLimit(`papi:${ip}`, 300, 60);
    const rel = new URL(req.url).pathname.replace(new RegExp(`^/api/${scope}(/|$)`), "").replace(/\/+$/, "");
    const hits = routes.flatMap((r) => {
      const m = r.re.exec(rel);
      return m ? [{ r, m }] : [];
    });
    if (hits.length === 0) throw new PErr(404, "NotFoundHttpException", "The requested resource does not exist on the system.");
    const hit = hits.find((h) => h.r.method === req.method);
    if (!hit) throw new PErr(405, "MethodNotAllowedHttpException", "The method is not supported for this endpoint.");
    const { user, key } = await authenticateApiKey(req, hit.r.kind, hit.r.resource, hit.r.need);
    return await hit.r.run({ req, user, key, ip, m: hit.m });
  } catch (e) {
    return toErrorResponse(e, req);
  }
}

/** Baca body JSON. Body kosong dianggap objek kosong. */
export async function readJson(req: Request): Promise<unknown> {
  const text = await req.text();
  if (text.length > MAX_BODY) throw new PErr(413, "RequestEntityTooLargeHttpException", "The request body is too large.");
  if (!text.trim()) return {};
  try {
    return JSON.parse(text);
  } catch {
    throw new PErr(400, "BadRequestException", "The JSON data passed in the request appears to be malformed: Syntax error");
  }
}

/** Ambil ID angka dari parameter path, atau 404 bila bukan angka. */
export function idParam(m: RegExpExecArray, name: string, parse: (raw: string) => number | null): number {
  const n = parse(m.groups?.[name] ?? "");
  if (n === null) throw nfErr();
  return n;
}

export const one = (object: string, attributes: Record<string, unknown>, status = 200): Response =>
  Response.json({ object, attributes }, { status, headers: NO_STORE });

export const noContent = (): Response => new Response(null, { status: 204, headers: NO_STORE });

/** Daftar dengan paginasi ?page= dan ?per_page=, bentuk {object:"list", data:[...], meta:{pagination}}. */
export async function paged<T>(
  req: Request,
  object: string,
  count: () => Promise<number>,
  find: (skip: number, take: number) => Promise<T[]>,
  ser: (row: T) => Record<string, unknown>,
): Promise<Response> {
  const { page, perPage } = parsePagination(new URL(req.url).searchParams);
  const [total, rows] = await Promise.all([count(), find((page - 1) * perPage, perPage)]);
  return Response.json(
    {
      object: "list",
      data: rows.map((r) => ({ object, attributes: ser(r) })),
      meta: { pagination: pageMeta(total, page, perPage, rows.length) },
    },
    { headers: NO_STORE },
  );
}

// ───────────── Include dan tipe bersama ─────────────

export const appServerInclude = {
  egg: { include: { variables: true, nest: { select: { extId: true } } } },
  node: { include: { location: true } },
  owner: { select: { extId: true } },
  variables: true,
  allocations: true,
  primaryAllocation: true,
} satisfies Prisma.ServerInclude;
export type AppServer = Prisma.ServerGetPayload<{ include: typeof appServerInclude }>;

export const nodeInclude = { location: { select: { extId: true } } } satisfies Prisma.NodeInclude;
export const eggInclude = { nest: { select: { extId: true } } } satisfies Prisma.EggInclude;
export const userSelect = {
  id: true,
  extId: true,
  username: true,
  email: true,
  role: true,
  totpEnabled: true,
  createdAt: true,
  updatedAt: true,
} satisfies Prisma.UserSelect;

// ───────────── Serializer: baris database -> atribut seperti Pterodactyl ─────────────

/** Angka kapasitas node dengan overallocate, sama seperti di panel. */
export const nodeMemCap = (n: { memoryMb: number; memoryOverallocate: number }): number =>
  Math.floor((n.memoryMb * (100 + n.memoryOverallocate)) / 100);
export const nodeDiskCap = (n: { diskMb: number; diskOverallocate: number }): number =>
  Math.floor((n.diskMb * (100 + n.diskOverallocate)) / 100);

const limitsOf = (s: { memoryMb: number; swapMb: number; diskMb: number; cpuPercent: number }) => ({
  memory: s.memoryMb,
  swap: s.swapMb,
  disk: s.diskMb,
  io: 500,
  cpu: s.cpuPercent,
});

export const ser = {
  server: (s: AppServer) => ({
    id: s.extId,
    external_id: null,
    uuid: s.id,
    identifier: s.shortId,
    name: s.name,
    description: s.description ?? "",
    status: s.status === "INSTALLING" ? "installing" : s.status === "INSTALL_FAILED" ? "install_failed" : s.suspended ? "suspended" : null,
    suspended: s.suspended,
    limits: { ...limitsOf(s), threads: null, oom_disabled: true },
    feature_limits: { databases: 0, allocations: 1, backups: 0 },
    user: s.owner.extId,
    node: s.node.extId,
    allocation: s.primaryAllocation?.extId ?? null,
    nest: s.egg.nest?.extId ?? null,
    egg: s.egg.extId,
    container: {
      startup_command: s.startupOverride ?? s.egg.startup,
      image: s.imageOverride ?? s.egg.dockerImage,
      installed: s.installedAt ? 1 : 0,
      environment: {},
    },
    created_at: s.createdAt,
    updated_at: s.updatedAt,
  }),

  /** Server milik pemilik key (PLTC). Menyertakan identifier yang dipakai di /api/client. */
  clientServer: (s: AppServer, user: User) => {
    const prim = s.primaryAllocation ?? s.allocations[0];
    return {
      server_owner: s.ownerId === user.id,
      identifier: s.shortId,
      uuid: s.id,
      name: s.name,
      description: s.description ?? "",
      node: s.node.name,
      status: s.status === "INSTALLING" ? "installing" : s.status === "INSTALL_FAILED" ? "install_failed" : null,
      is_suspended: s.suspended,
      is_installing: s.status === "INSTALLING",
      current_state: clientState(s.status),
      limits: limitsOf(s),
      feature_limits: { databases: 0, allocations: 1, backups: 0 },
      allocation: prim ? { ip: prim.alias ?? prim.ip, port: prim.port } : null,
    };
  },

  node: (n: {
    extId: number; id: string; name: string; description: string | null; memoryMb: number; memoryOverallocate: number;
    diskMb: number; diskOverallocate: number; uploadLimitMb: number; maintenance: boolean; createdAt: Date; updatedAt: Date;
    location: { extId: number };
  }) => ({
    id: n.extId,
    uuid: n.id,
    name: n.name,
    description: n.description ?? "",
    location_id: n.location.extId,
    memory: n.memoryMb,
    memory_overallocate: n.memoryOverallocate,
    disk: n.diskMb,
    disk_overallocate: n.diskOverallocate,
    upload_size: n.uploadLimitMb,
    maintenance_mode: n.maintenance,
    created_at: n.createdAt,
    updated_at: n.updatedAt,
  }),

  location: (l: { extId: number; short: string; description: string | null; createdAt: Date }) => ({
    id: l.extId,
    short: l.short,
    long: l.description ?? "",
    created_at: l.createdAt,
    updated_at: l.createdAt,
  }),

  nest: (n: { extId: number; id: string; name: string; author: string | null; description: string | null; createdAt: Date }) => ({
    id: n.extId,
    uuid: n.id,
    author: n.author ?? "kenverse",
    name: n.name,
    description: n.description ?? "",
    created_at: n.createdAt,
    updated_at: n.createdAt,
  }),

  egg: (e: {
    extId: number; id: string; name: string; author: string | null; description: string | null; dockerImage: string;
    startup: string; createdAt: Date; updatedAt: Date; nest: { extId: number } | null;
  }) => ({
    id: e.extId,
    uuid: e.id,
    nest: e.nest?.extId ?? null,
    author: e.author ?? "kenverse",
    name: e.name,
    description: e.description ?? "",
    docker_image: e.dockerImage,
    startup: e.startup,
    created_at: e.createdAt,
    updated_at: e.updatedAt,
  }),

  /** Pengguna. Password dan secret 2FA tidak pernah ikut. */
  user: (u: { extId: number; id: string; username: string; email: string; role: string; totpEnabled: boolean; createdAt: Date; updatedAt: Date }) => ({
    id: u.extId,
    uuid: u.id,
    external_id: null,
    username: u.username,
    email: u.email,
    first_name: "",
    last_name: "",
    language: "en",
    root_admin: u.role === "ADMIN",
    "2fa": u.totpEnabled,
    created_at: u.createdAt,
    updated_at: u.updatedAt,
  }),

  account: (u: User) => ({
    id: u.extId,
    admin: u.role === "ADMIN",
    username: u.username,
    email: u.email,
    first_name: "",
    last_name: "",
    language: "en",
    "2fa_enabled": u.totpEnabled,
    created_at: u.createdAt,
    updated_at: u.updatedAt,
  }),
};
