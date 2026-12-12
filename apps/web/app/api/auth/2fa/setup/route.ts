import QRCode from "qrcode";
import { prisma } from "@kenverse/db";
import { encryptSecret } from "@/lib/crypto";
import { HttpError, route } from "@/lib/http";
import { generateSecret, otpauthUri } from "@/lib/totp";

export const dynamic = "force-dynamic";

export const POST = route({ limit: { key: "2fa-setup", max: 10, windowSec: 600 } }, async ({ user }) => {
  if (user!.totpEnabled) throw new HttpError(409, "2FA sudah aktif", "already_enabled");
  const secret = generateSecret();
  await prisma.user.update({ where: { id: user!.id }, data: { totpSecretEnc: encryptSecret(secret) } });
  const uri = otpauthUri(user!.email, "kenverse", secret);
  const qr = await QRCode.toDataURL(uri, { margin: 1, width: 224 });
  return { secret, uri, qr };
});
