import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { route } from "@/lib/http";
import { isNodeOnline, rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

const body = z.object({ suspended: z.boolean() });

/** Admin: tangguhkan (matikan server dan blokir start) atau aktifkan kembali. */
export const POST = route({ auth: "admin", body }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  await prisma.server.update({ where: { id: s.id }, data: { suspended: body.suspended } });
  let stopped = false;
  if (body.suspended && (await isNodeOnline(s.nodeId))) {
    try {
      await rpc(s.nodeId, "server.power", { serverId: s.id, action: "stop" });
      stopped = true;
    } catch {
      stopped = false;
    }
  }
  await audit({ user, ip, req }, body.suspended ? "server.suspend" : "server.unsuspend", "server", s.id, { name: s.name });
  return { ok: true, stopped };
});
