import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { buildDaemonConfig, getServerFor, serverInclude } from "@/lib/servers";

export const dynamic = "force-dynamic";

const body = z.object({ action: z.enum(["start", "stop", "restart", "kill"]) });

export const POST = route({ body }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  if (s.suspended && body.action !== "stop" && body.action !== "kill") {
    throw new HttpError(403, "Server ditangguhkan admin. Aktifkan dulu untuk menyalakan.", "suspended");
  }
  if (body.action === "start" || body.action === "restart") {
    // pastikan daemon memakai konfigurasi terbaru
    const fresh = await prisma.server.findUniqueOrThrow({ where: { id: s.id }, include: serverInclude });
    await rpc(s.nodeId, "server.sync", buildDaemonConfig(fresh));
  }
  await rpc(s.nodeId, "server.power", { serverId: s.id, action: body.action });
  await audit({ user, ip, req }, `server.power.${body.action}`, "server", s.id, { name: s.name });
  return { ok: true };
});
