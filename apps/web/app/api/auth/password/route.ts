import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";
import { hashPassword, verifyPassword } from "@/lib/password";
import { passwordSchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

const body = z.object({ current: z.string().min(1).max(256), next: passwordSchema });

export const POST = route({ body, limit: { key: "pwchange", max: 10, windowSec: 600 } }, async ({ body, user, session, req, ip }) => {
  if (!(await verifyPassword(body.current, user!.passwordHash))) throw new HttpError(403, "Password saat ini salah", "bad_password");
  if (body.next.toLowerCase() === user!.username.toLowerCase() || body.next.toLowerCase() === user!.email.toLowerCase()) {
    throw new HttpError(400, "Password tidak boleh sama dengan username/email", "validation");
  }
  await prisma.user.update({ where: { id: user!.id }, data: { passwordHash: await hashPassword(body.next) } });
  // sesi lain dicabut
  await prisma.session.deleteMany({ where: { userId: user!.id, id: { not: session!.id } } });
  await audit({ user, ip, req }, "auth.password.change", "user", user!.id);
  return { ok: true };
});
