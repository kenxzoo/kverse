import { NextResponse } from "next/server";
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { decryptSecret, sha256Hex } from "@/lib/crypto";
import { HttpError, rateLimit, route } from "@/lib/http";
import { dummyHash, verifyPassword } from "@/lib/password";
import { createSession, setAuthCookies } from "@/lib/session";
import { verifyTotp } from "@/lib/totp";

export const dynamic = "force-dynamic";

const body = z.object({
  identifier: z.string().min(1).max(254),
  password: z.string().min(1).max(256),
  totp: z.string().max(20).optional(),
});

const MAX_FAILS = 5;
const LOCK_MIN = 15;

export const POST = route({ auth: "none", body, limit: { key: "login", max: 15, windowSec: 60 } }, async ({ body, req, ip }) => {
  const ident = body.identifier.trim();
  await rateLimit(`login-id:${sha256Hex(ident.toLowerCase())}`, 8, 300);

  const user = await prisma.user.findFirst({
    where: { OR: [{ email: { equals: ident, mode: "insensitive" } }, { username: { equals: ident, mode: "insensitive" } }] },
  });
  if (user?.lockedUntil && user.lockedUntil > new Date()) {
    throw new HttpError(423, "Akun dikunci sementara karena terlalu banyak percobaan gagal. Coba lagi nanti.", "locked");
  }

  const fail = async (reason: string): Promise<never> => {
    if (user) {
      const n = user.failedLogins + 1;
      await prisma.user.update({
        where: { id: user.id },
        data: n >= MAX_FAILS ? { failedLogins: 0, lockedUntil: new Date(Date.now() + LOCK_MIN * 60_000) } : { failedLogins: n },
      });
    }
    await audit({ user: null, ip, req }, "auth.login.failed", "user", user?.id, { reason, userExists: !!user });
    throw new HttpError(401, "Email/username atau password salah", "bad_credentials");
  };

  let valid = false;
  if (user) valid = await verifyPassword(body.password, user.passwordHash);
  else await verifyPassword(body.password, await dummyHash());
  if (!user || !valid) return fail("password");

  let totpStep: number | null = null;
  if (user.totpEnabled && user.totpSecretEnc) {
    const code = (body.totp ?? "").trim();
    if (!code) return NextResponse.json({ needTotp: true });
    if (/^\d{6}$/.test(code)) {
      totpStep = verifyTotp(decryptSecret(user.totpSecretEnc), code, Date.now(), user.totpLastStep);
      if (totpStep === null) return fail("totp");
    } else {
      // kode pemulihan sekali pakai
      const codes = await prisma.recoveryCode.findMany({ where: { userId: user.id, usedAt: null } });
      let used = false;
      for (const rc of codes) {
        if (await verifyPassword(code.toLowerCase(), rc.codeHash)) {
          await prisma.recoveryCode.update({ where: { id: rc.id }, data: { usedAt: new Date() } });
          used = true;
          break;
        }
      }
      if (!used) return fail("recovery");
    }
  }

  await prisma.user.update({
    where: { id: user.id },
    data: { failedLogins: 0, lockedUntil: null, ...(totpStep !== null ? { totpLastStep: totpStep } : {}) },
  });
  const s = await createSession(user.id, ip, req.headers.get("user-agent"));
  await audit({ user, ip, req }, "auth.login", "user", user.id);
  const res = NextResponse.json({ ok: true, user: { id: user.id, username: user.username, role: user.role } });
  setAuthCookies(res, s.token, s.csrf, s.expiresAt);
  return res;
});
