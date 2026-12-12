import { NextResponse } from "next/server";
import type { NextRequest } from "next/server";

// Penjaga ringan: hanya memeriksa keberadaan cookie. Validasi sesi sebenarnya di server.
export function middleware(req: NextRequest) {
  if (!req.cookies.get("kv_session")) {
    const url = req.nextUrl.clone();
    url.pathname = "/login";
    url.search = "";
    return NextResponse.redirect(url);
  }
  return NextResponse.next();
}

export const config = {
  matcher: ["/dashboard/:path*", "/servers/:path*", "/admin/:path*", "/account/:path*"],
};
