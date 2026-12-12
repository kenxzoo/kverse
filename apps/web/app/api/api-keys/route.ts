import { z } from "zod";
import { prisma } from "@kenverse/db";
import { CATALOG, validatePermissions, type KeyKind } from "@/lib/apikey-core";
import { createApiKey } from "@/lib/apikeys";
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";

export const dynamic = "force-dynamic";

const MAX_ACTIVE = 20;

// Daftar API key milik akun yang sedang login (hanya yang belum dicabut).
export const GET = route({}, async ({ user }) => {
  const keys = await prisma.apiKey.findMany({
    where: { userId: user!.id, revokedAt: null },
    orderBy: { createdAt: "desc" },
    select: { id: true, name: true, kind: true, prefix: true, permissions: true, createdAt: true, lastUsedAt: true },
  });
  return { keys, catalog: CATALOG, isAdmin: user!.role === "ADMIN" };
});

const body = z.object({
  name: z.string().trim().min(1, "wajib diisi").max(60),
  kind: z.enum(["PLTA", "PLTC"]),
  permissions: z.record(z.string(), z.string()).default({}),
});

// Token asli hanya dikembalikan di sini, sekali. Setelah itu tidak bisa dilihat lagi.
export const POST = route({ body, limit: { key: "apikey-create", max: 20, windowSec: 300 } }, async ({ body, user, req, ip }) => {
  if (body.kind === "PLTA" && user!.role !== "ADMIN") {
    throw new HttpError(403, "Hanya admin yang bisa membuat API key PLTA", "forbidden");
  }
  const v = validatePermissions(body.kind as KeyKind, body.permissions);
  if (!v.ok) throw new HttpError(400, v.message, "validation");
  const active = await prisma.apiKey.count({ where: { userId: user!.id, revokedAt: null } });
  if (active >= MAX_ACTIVE) throw new HttpError(409, `Maksimal ${MAX_ACTIVE} API key aktif. Cabut yang tidak dipakai.`, "limit");

  const { token, row } = await createApiKey(user!.id, body.name, body.kind as KeyKind, v.perms);
  await audit({ user, ip, req }, "apikey.create", "apikey", row.id, { name: row.name, kind: row.kind });
  return {
    key: { id: row.id, name: row.name, kind: row.kind, prefix: row.prefix, permissions: v.perms, createdAt: row.createdAt, lastUsedAt: null },
    token,
  };
});
