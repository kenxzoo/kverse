import { cookies } from "next/headers";
import type { NextResponse } from "next/server";
import { prisma } from "@kenverse/db";
import { env } from "./env";
import { hmacHex, randomToken, sha256Hex } from "./crypto";

export const SESSION_COOKIE = "kv_session";
export const CSRF_COOKIE = "kv_csrf";
const TTL_MS = 7 * 24 * 3600 * 1000;

export const csrfTokenFor = (secret: string): string => hmacHex(env().AUTH_SECRET, "csrf:" + secret);

export function tokenFromCookieHeader(header: string | null): string | undefined {
  if (!header) return undefined;
  for (const part of header.split(";")) {
    const i = part.indexOf("=");
    if (i > 0 && part.slice(0, i).trim() === SESSION_COOKIE) return part.slice(i + 1).trim();
  }
  return undefined;
}

export async function createSession(userId: string, ip: string, ua: string | null) {
  const token = randomToken(32);
  const csrfSecret = randomToken(24);
  const expiresAt = new Date(Date.now() + TTL_MS);
  await prisma.session.create({
    data: { userId, tokenHash: sha256Hex(token), csrfSecret, ip, userAgent: ua?.slice(0, 255) ?? null, expiresAt },
  });
  return { token, csrf: csrfTokenFor(csrfSecret), expiresAt };
}

export function setAuthCookies(res: NextResponse, token: string, csrf: string, expires: Date): void {
  const secure = env().secure;
  res.cookies.set(SESSION_COOKIE, token, { httpOnly: true, secure, sameSite: "lax", path: "/", expires });
  res.cookies.set(CSRF_COOKIE, csrf, { httpOnly: false, secure, sameSite: "lax", path: "/", expires });
}

export function clearAuthCookies(res: NextResponse): void {
  res.cookies.set(SESSION_COOKIE, "", { path: "/", maxAge: 0 });
  res.cookies.set(CSRF_COOKIE, "", { path: "/", maxAge: 0 });
}

export async function loadSession(token: string | undefined) {
  if (!token || token.length > 100) return null;
  const s = await prisma.session.findUnique({ where: { tokenHash: sha256Hex(token) }, include: { user: true } });
  if (!s || s.expiresAt < new Date()) return null;
  if (Date.now() - s.lastUsedAt.getTime() > 60_000) {
    prisma.session.update({ where: { id: s.id }, data: { lastUsedAt: new Date() } }).catch(() => undefined);
  }
  return s;
}

/** Untuk Server Component. */
export async function currentSession() {
  return loadSession(cookies().get(SESSION_COOKIE)?.value);
}
