import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { decryptSecret } from "@/lib/crypto";
import { HttpError, route } from "@/lib/http";
import { verifyPassword } from "@/lib/password";
import { verifyTotp } from "@/lib/totp";

export const dynamic = "force-dynamic";

const body = z.object({ password: z.string().min(1).max(256), code: z.string().regex(/^\d{6}$/, "kode 6 digit") });

export const POST = route({ body, limit: { key: "2fa-disable", max: 10, windowSec: 600 } }, async ({ body, user, req, ip }) => {
  if (!user!.totpEnabled || !user!.totpSecretEnc) throw new HttpError(409, "2FA belum aktif", "bad_state");
  if (!(await verifyPassword(body.password, user!.passwordHash))) throw new HttpError(403, "Password salah", "bad_password");
  if (verifyTotp(decryptSecret(user!.totpSecretEnc), body.code) === null) throw new HttpError(400, "Kode salah", "bad_code");
  await prisma.$transaction([
    prisma.user.update({ where: { id: user!.id }, data: { totpEnabled: false, totpSecretEnc: null, totpLastStep: null } }),
    prisma.recoveryCode.deleteMany({ where: { userId: user!.id } }),
  ]);
  await audit({ user, ip, req }, "auth.2fa.disable", "user", user!.id);
  return { ok: true };
});
