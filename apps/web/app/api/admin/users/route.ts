import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { mapDbError, route } from "@/lib/http";
import { hashPassword } from "@/lib/password";
import { emailSchema, passwordSchema, usernameSchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

const body = z.object({ email: emailSchema, username: usernameSchema, password: passwordSchema, role: z.enum(["ADMIN", "USER"]).default("USER") });

export const GET = route({ auth: "admin" }, async () => {
  const users = await prisma.user.findMany({
    orderBy: { createdAt: "asc" },
    select: { id: true, email: true, username: true, role: true, totpEnabled: true, createdAt: true, lockedUntil: true, _count: { select: { servers: true } } },
  });
  return { users };
});

export const POST = route({ auth: "admin", body }, async ({ body, user, req, ip }) => {
  try {
    const u = await prisma.user.create({
      data: { email: body.email, username: body.username.toLowerCase(), role: body.role, passwordHash: await hashPassword(body.password) },
    });
    await audit({ user, ip, req }, "user.create", "user", u.id, { username: u.username, role: u.role });
    return { user: { id: u.id } };
  } catch (e) {
    throw mapDbError(e);
  }
});
