import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route, uuid } from "@/lib/http";
import { descSchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

const body = z.object({ short: z.string().trim().regex(/^[a-z0-9-]{2,32}$/).optional(), description: descSchema });

export const PATCH = route({ auth: "admin", body }, async ({ body, params, user, req, ip }) => {
  try {
    const l = await prisma.location.update({ where: { id: uuid(params.id) }, data: body });
    await audit({ user, ip, req }, "location.update", "location", l.id);
    return { location: l };
  } catch (e) {
    throw mapDbError(e);
  }
});

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id);
  if ((await prisma.node.count({ where: { locationId: id } })) > 0) throw new HttpError(409, "Lokasi masih dipakai node", "in_use");
  await prisma.location.delete({ where: { id } }).catch((e) => {
    throw mapDbError(e);
  });
  await audit({ user, ip, req }, "location.delete", "location", id);
  return { ok: true };
});
