import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { route, uuid } from "@/lib/http";
import { createEnrollCommand, newNodeToken } from "@/lib/nodes";

export const dynamic = "force-dynamic";

/** Rotasi token: token lama langsung tidak berlaku untuk koneksi baru. */
export const POST = route({ auth: "admin", limit: { key: "node-token", max: 20, windowSec: 600 } }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id);
  const t = newNodeToken();
  await prisma.node.update({ where: { id }, data: { tokenId: t.tokenId, tokenHash: t.hash, tokenRotatedAt: new Date() } });
  await audit({ user, ip, req }, "node.token.rotate", "node", id);
  const enroll = await createEnrollCommand(id, t.token);
  return { token: t.token, installCommand: enroll.command, expiresInSec: enroll.expiresInSec };
});
