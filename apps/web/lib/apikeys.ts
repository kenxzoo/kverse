import { Prisma, prisma } from "@kenverse/db";
import {
  allows,
  displayPrefix,
  generateToken,
  hashToken,
  isWellFormed,
  parseBearer,
  type KeyKind,
  type Need,
} from "./apikey-core";
import { HttpError, rateLimit } from "./http";

/** Buat API key baru. Token asli dikembalikan sekali; database hanya menyimpan hash-nya. */
export async function createApiKey(userId: string, name: string, kind: KeyKind, perms: Record<string, string>) {
  const token = generateToken();
  const row = await prisma.apiKey.create({
    data: {
      userId,
      name,
      kind,
      prefix: displayPrefix(token),
      tokenHash: hashToken(token),
      permissions: perms as Prisma.InputJsonValue,
    },
  });
  return { token, row };
}

/**
 * Autentikasi permintaan API (application/client) dengan Bearer API key.
 * Urutan: format -> pemilik key -> jenis key -> rate limit per key -> izin resource.
 */
export async function authenticateApiKey(req: Request, kind: KeyKind, resource: string, need: Need) {
  const token = parseBearer(req.headers.get("authorization"));
  if (!token) throw new HttpError(401, "Access to this endpoint must include an Authorization header.", "unauthenticated");
  if (!isWellFormed(token)) throw new HttpError(401, "The provided API key is invalid.", "unauthenticated");

  const key = await prisma.apiKey.findUnique({ where: { tokenHash: hashToken(token) }, include: { user: true } });
  if (!key || key.revokedAt) throw new HttpError(401, "The provided API key is invalid.", "unauthenticated");
  if (key.kind !== kind) {
    throw new HttpError(403, "This API key cannot access this endpoint.", "wrong_kind");
  }
  if (key.kind === "PLTA" && key.user.role !== "ADMIN") {
    throw new HttpError(403, "You do not have permission to access this resource.", "forbidden");
  }
  await rateLimit(`apikey:${key.id}`, 120, 60);
  if (!allows(key.permissions, resource, need)) {
    throw new HttpError(403, "You do not have permission to access this resource.", "forbidden");
  }
  // lastUsedAt ditulis paling sering sekali per menit agar tidak membebani database
  if (!key.lastUsedAt || Date.now() - key.lastUsedAt.getTime() > 60_000) {
    prisma.apiKey.update({ where: { id: key.id }, data: { lastUsedAt: new Date() } }).catch(() => undefined);
  }
  return { key, user: key.user };
}
