// Membuat akun admin pertama. Exit: 0 = dibuat, 10 = sudah ada, 2 = input tidak valid.
// Password HANYA dibaca dari env KENVERSE_ADMIN_PASSWORD (tidak pernah dari argumen).
import { randomBytes } from "node:crypto";
import { PrismaClient } from "@prisma/client";
import { argon2id } from "hash-wasm";

const email = (process.env.KENVERSE_ADMIN_EMAIL ?? "").trim().toLowerCase();
const username = (process.env.KENVERSE_ADMIN_USER ?? "").trim().toLowerCase();
const password = process.env.KENVERSE_ADMIN_PASSWORD ?? "";
delete process.env.KENVERSE_ADMIN_PASSWORD;

const bad = (m) => {
  console.error("[create-admin] " + m);
  process.exit(2);
};
if (!/^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$/.test(email)) bad("email tidak valid");
if (!/^[A-Za-z0-9_.-]{3,32}$/.test(username)) bad("username tidak valid");
if (password.length < 12) bad("password minimal 12 karakter");
if (password.toLowerCase() === username || password.toLowerCase() === email) bad("password tidak boleh sama dengan username/email");

const prisma = new PrismaClient();
try {
  const existing = await prisma.user.findFirst({ where: { OR: [{ role: "ADMIN" }, { email }, { username }] } });
  if (existing) {
    console.log("[create-admin] admin/akun sudah ada, tidak dibuat ulang.");
    process.exitCode = 10;
  } else {
    // parameter sama dengan apps/web/lib/password.ts
    const passwordHash = await argon2id({ password, salt: randomBytes(16), parallelism: 1, iterations: 2, memorySize: 19456, hashLength: 32, outputType: "encoded" });
    await prisma.user.create({ data: { email, username, passwordHash, role: "ADMIN" } });
    await prisma.auditLog.create({ data: { actorLabel: "installer", action: "user.create", targetType: "user", metadata: { username, role: "ADMIN" } } });
    console.log(`[create-admin] admin dibuat: ${username}`);
  }
} finally {
  await prisma.$disconnect();
}
