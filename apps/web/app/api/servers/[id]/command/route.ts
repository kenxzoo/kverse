import { z } from "zod";
import { audit } from "@/lib/audit";
import { route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

const body = z.object({ text: z.string().min(1).max(4096).refine((t) => !/[\r\n\0]/.test(t), "tidak boleh berisi baris baru") });

export const POST = route({ body, limit: { key: "cmd", max: 120, windowSec: 60 } }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  await rpc(s.nodeId, "server.command", { serverId: s.id, text: body.text });
  // isi perintah tidak dicatat (bisa memuat rahasia); hanya panjangnya
  await audit({ user, ip, req }, "server.command", "server", s.id, { length: body.text.length });
  return { ok: true };
});
