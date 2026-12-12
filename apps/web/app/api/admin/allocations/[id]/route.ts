import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, notFound, route, uuid } from "@/lib/http";

export const dynamic = "force-dynamic";

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id);
  const a = await prisma.allocation.findUnique({ where: { id } });
  if (!a) throw notFound("Alokasi");
  if (a.serverId) throw new HttpError(409, "Alokasi sedang dipakai server", "in_use");
  await prisma.allocation.delete({ where: { id } });
  await audit({ user, ip, req }, "allocation.delete", "node", a.nodeId, { port: a.port });
  return { ok: true };
});
