import { NextResponse } from "next/server";
import { route } from "@/lib/http";
import { CSRF_COOKIE, csrfTokenFor } from "@/lib/session";
import { env } from "@/lib/env";

export const dynamic = "force-dynamic";

export const GET = route({}, async ({ user, session }) => {
  const csrf = csrfTokenFor(session!.csrfSecret);
  const res = NextResponse.json({
    user: { id: user!.id, email: user!.email, username: user!.username, role: user!.role, totpEnabled: user!.totpEnabled },
    csrf,
  });
  res.cookies.set(CSRF_COOKIE, csrf, { httpOnly: false, secure: env().secure, sameSite: "lax", path: "/", expires: session!.expiresAt });
  return res;
});
