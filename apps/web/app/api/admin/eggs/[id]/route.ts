import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route, uuid } from "@/lib/http";
import { eggBodySchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

export const PATCH = route({ auth: "admin", body: eggBodySchema }, async ({ body, params, user, req, ip }) => {
  const id = uuid(params.id, "Egg");
  const { variables, ...egg } = body;
  try {
    await prisma.$transaction(async (tx) => {
      await tx.egg.update({ where: { id }, data: { ...egg, installImage: egg.installImage || null } });
      const keys = variables.map((v) => v.envKey);
      await tx.eggVariable.deleteMany({ where: { eggId: id, envKey: { notIn: keys } } });
      for (const v of variables) {
        const data = { ...v, rules: v.rules as object };
        await tx.eggVariable.upsert({ where: { eggId_envKey: { eggId: id, envKey: v.envKey } }, update: data, create: { ...data, eggId: id } });
      }
    });
  } catch (e) {
    throw mapDbError(e);
  }
  await audit({ user, ip, req }, "egg.update", "egg", id, { name: egg.name });
  return { ok: true };
});

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id, "Egg");
  if ((await prisma.server.count({ where: { eggId: id } })) > 0) throw new HttpError(409, "Egg masih dipakai server", "in_use");
  await prisma.egg.delete({ where: { id } }).catch((e) => {
    throw mapDbError(e);
  });
  await audit({ user, ip, req }, "egg.delete", "egg", id);
  return { ok: true };
});
