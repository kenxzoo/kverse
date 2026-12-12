import { z } from "zod";
import { prisma } from "@kenverse/db";
import { env } from "@/lib/env";
import { HttpError, mapDbError, route } from "@/lib/http";
import { hashPassword } from "@/lib/password";
import { emailSchema, passwordSchema, usernameSchema } from "@/lib/schemas";
import { audit } from "@/lib/audit";

export const dynamic = "force-dynamic";

const body = z.object({ email: emailSchema, username: usernameSchema, password: passwordSchema });

export const POST = route(
  { auth: "none", body, limit: { key: "register", max: 5, windowSec: 3600 } },
  async ({ body, req, ip }) => {
    if (!env().allowRegistration) throw new HttpError(403, "Pendaftaran ditutup. Hubungi admin.", "registration_closed");
    const passwordHash = await hashPassword(body.password);
    try {
      const u = await prisma.user.create({ data: { email: body.email, username: body.username.toLowerCase(), passwordHash } });
      await audit({ user: null, ip, req }, "auth.register", "user", u.id, { username: u.username }, u.username);
    } catch (e) {
      throw mapDbError(e);
    }
    return { ok: true };
  },
);
