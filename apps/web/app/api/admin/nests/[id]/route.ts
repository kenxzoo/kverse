import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route, uuid } from "@/lib/http";

export const dynamic = "force-dynamic";

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id, "Nest");
  if ((await prisma.egg.count({ where: { nestId: id } })) > 0) throw new HttpError(409, "Nest masih berisi egg. Pindahkan atau hapus egg-nya dulu.", "in_use");
  await prisma.nest.delete({ where: { id } }).catch((e) => {
    throw mapDbError(e);
  });
  await audit({ user, ip, req }, "nest.delete", "nest", id);
  return { ok: true };
});
