import { randomBytes } from "node:crypto";
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { decryptSecret } from "@/lib/crypto";
import { HttpError, route } from "@/lib/http";
import { hashPassword } from "@/lib/password";
import { verifyTotp } from "@/lib/totp";

export const dynamic = "force-dynamic";

const body = z.object({ code: z.string().regex(/^\d{6}$/, "kode 6 digit") });

export const POST = route({ body, limit: { key: "2fa-enable", max: 10, windowSec: 600 } }, async ({ body, user, req, ip }) => {
  if (user!.totpEnabled || !user!.totpSecretEnc) throw new HttpError(409, "Mulai dari pengaturan 2FA terlebih dulu", "bad_state");
  const step = verifyTotp(decryptSecret(user!.totpSecretEnc), body.code);
  if (step === null) throw new HttpError(400, "Kode salah atau kedaluwarsa", "bad_code");
  const codes = Array.from({ length: 8 }, () => {
    const h = randomBytes(5).toString("hex");
    return `${h.slice(0, 5)}-${h.slice(5)}`;
  });
  const hashes = await Promise.all(codes.map((c) => hashPassword(c)));
  await prisma.$transaction([
    prisma.user.update({ where: { id: user!.id }, data: { totpEnabled: true, totpLastStep: step } }),
    prisma.recoveryCode.deleteMany({ where: { userId: user!.id } }),
    prisma.recoveryCode.createMany({ data: hashes.map((codeHash) => ({ userId: user!.id, codeHash })) }),
  ]);
  await audit({ user, ip, req }, "auth.2fa.enable", "user", user!.id);
  return { recoveryCodes: codes };
});
