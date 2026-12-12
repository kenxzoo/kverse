import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route, uuid } from "@/lib/http";
import { nodePatch } from "@/lib/schemas";

export const dynamic = "force-dynamic";

export const PATCH = route({ auth: "admin", body: nodePatch }, async ({ body, params, user, req, ip }) => {
  try {
    const n = await prisma.node.update({ where: { id: uuid(params.id) }, data: body });
    await audit({ user, ip, req }, "node.update", "node", n.id, { name: n.name });
    return { ok: true };
  } catch (e) {
    throw mapDbError(e);
  }
});

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id);
  if ((await prisma.server.count({ where: { nodeId: id } })) > 0) throw new HttpError(409, "Node masih memiliki server", "in_use");
  await prisma.node.delete({ where: { id } }).catch((e) => {
    throw mapDbError(e);
  });
  await audit({ user, ip, req }, "node.delete", "node", id);
  return { ok: true };
});
