import { SignJWT } from "jose";
import { env } from "@/lib/env";
import { route } from "@/lib/http";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

/** JWT pendek (60 detik) untuk membuka WebSocket console ke gateway. */
export const POST = route({ limit: { key: "ws-token", max: 60, windowSec: 60 } }, async ({ params, user }) => {
  const s = await getServerFor(user!, params.id);
  const key = new TextEncoder().encode(env().WS_JWT_SECRET);
  const token = await new SignJWT({ sid: s.id, nid: s.nodeId, uid: user!.id })
    .setProtectedHeader({ alg: "HS256" })
    .setIssuedAt()
    .setExpirationTime("60s")
    .sign(key);
  return { token };
});
