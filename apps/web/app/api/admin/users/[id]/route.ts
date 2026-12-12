import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route, uuid } from "@/lib/http";
import { hashPassword } from "@/lib/password";
import { emailSchema, passwordSchema, usernameSchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

const body = z.object({
  email: emailSchema.optional(),
  username: usernameSchema.optional(),
  role: z.enum(["ADMIN", "USER"]).optional(),
  password: passwordSchema.optional(),
  resetTotp: z.boolean().optional(),
  unlock: z.boolean().optional(),
});

export const PATCH = route({ auth: "admin", body }, async ({ body, params, user, req, ip }) => {
  const id = uuid(params.id, "User");
  if (id === user!.id && body.role && body.role !== "ADMIN") throw new HttpError(400, "Tidak bisa menurunkan role akunmu sendiri", "validation");
  const data: Record<string, unknown> = {};
  if (body.email) data.email = body.email;
  if (body.username) data.username = body.username.toLowerCase();
  if (body.role) data.role = body.role;
  if (body.password) {
    data.passwordHash = await hashPassword(body.password);
  }
  if (body.resetTotp) Object.assign(data, { totpEnabled: false, totpSecretEnc: null, totpLastStep: null });
  if (body.unlock) Object.assign(data, { failedLogins: 0, lockedUntil: null });
  try {
    await prisma.$transaction(async (tx) => {
      await tx.user.update({ where: { id }, data });
      if (body.resetTotp) await tx.recoveryCode.deleteMany({ where: { userId: id } });
      if (body.password) await tx.session.deleteMany({ where: { userId: id } });
    });
  } catch (e) {
    throw mapDbError(e);
  }
  await audit({ user, ip, req }, "user.update", "user", id, { fields: Object.keys(body).filter((k) => k !== "password") });
  return { ok: true };
});

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const id = uuid(params.id, "User");
  if (id === user!.id) throw new HttpError(400, "Tidak bisa menghapus akunmu sendiri", "validation");
  if ((await prisma.server.count({ where: { ownerId: id } })) > 0) throw new HttpError(409, "User masih memiliki server", "in_use");
  await prisma.user.delete({ where: { id } }).catch((e) => {
    throw mapDbError(e);
  });
  await audit({ user, ip, req }, "user.delete", "user", id);
  return { ok: true };
});
