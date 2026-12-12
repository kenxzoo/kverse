import { NextResponse } from "next/server";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { route } from "@/lib/http";
import { clearAuthCookies } from "@/lib/session";

export const dynamic = "force-dynamic";

export const POST = route({}, async ({ session, user, req, ip }) => {
  if (session) await prisma.session.delete({ where: { id: session.id } }).catch(() => undefined);
  await audit({ user, ip, req }, "auth.logout");
  const res = NextResponse.json({ ok: true });
  clearAuthCookies(res);
  return res;
});
