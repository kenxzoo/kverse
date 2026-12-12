import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route, uuid } from "@/lib/http";

export const dynamic = "force-dynamic";

// Cabut API key milik sendiri. Key yang dicabut langsung tidak bisa dipakai lagi.
export const DELETE = route({}, async ({ params, user, req, ip }) => {
  const id = uuid(params.id, "API key");
  const r = await prisma.apiKey.updateMany({ where: { id, userId: user!.id, revokedAt: null }, data: { revokedAt: new Date() } });
  if (r.count === 0) throw new HttpError(404, "API key tidak ditemukan", "not_found");
  await audit({ user, ip, req }, "apikey.revoke", "apikey", id);
  return { ok: true };
});
