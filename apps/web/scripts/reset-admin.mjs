// Mengganti password akun admin yang sudah ada (dipanggil installer: --reset-admin-password).
// Exit: 0 = diganti, 2 = input tidak valid, 11 = akun admin tidak ditemukan.
// Password HANYA dibaca dari env KENVERSE_ADMIN_PASSWORD (tidak pernah dari argumen).
// Efek samping: lockout dibersihkan dan semua sesi login akun tersebut dicabut.
import { randomBytes } from "node:crypto";
import { PrismaClient } from "@prisma/client";
import { argon2id } from "hash-wasm";

const email = (process.env.KENVERSE_ADMIN_EMAIL ?? "").trim().toLowerCase();
const username = (process.env.KENVERSE_ADMIN_USER ?? "").trim().toLowerCase();
const password = process.env.KENVERSE_ADMIN_PASSWORD ?? "";
delete process.env.KENVERSE_ADMIN_PASSWORD;

const bad = (m) => {
  console.error("[reset-admin] " + m);
  process.exit(2);
};
if (!email && !username) bad("username atau email admin wajib diisi");
if (password.length < 12) bad("password minimal 12 karakter");
if (password.toLowerCase() === username || password.toLowerCase() === email) bad("password tidak boleh sama dengan username/email");

const match = [];
if (username) match.push({ username: { equals: username, mode: "insensitive" } });
if (email) match.push({ email: { equals: email, mode: "insensitive" } });

const prisma = new PrismaClient();
try {
  const user = await prisma.user.findFirst({ where: { role: "ADMIN", OR: match } });
  if (!user) {
    console.error("[reset-admin] akun admin tidak ditemukan");
    process.exitCode = 11;
  } else {
    // parameter sama dengan apps/web/lib/password.ts
    const passwordHash = await argon2id({ password, salt: randomBytes(16), parallelism: 1, iterations: 2, memorySize: 19456, hashLength: 32, outputType: "encoded" });
    await prisma.$transaction([
      prisma.user.update({ where: { id: user.id }, data: { passwordHash, failedLogins: 0, lockedUntil: null } }),
      prisma.session.deleteMany({ where: { userId: user.id } }),
      prisma.auditLog.create({
        data: { actorLabel: "installer", action: "user.password.reset", targetType: "user", targetId: user.id, metadata: { username: user.username, source: "installer" } },
      }),
    ]);
    console.log(`[reset-admin] password diganti: ${user.username}`);
  }
} finally {
  await prisma.$disconnect();
}
