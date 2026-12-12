import { z } from "zod";
import { audit } from "@/lib/audit";
import { route, HttpError } from "@/lib/http";
import { PROTOCOL_VERSION } from "@/lib/protocol";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

const p = z.string().min(1).max(1024);
const archiveName = p.refine((v) => /\.(zip|tar\.gz)$/i.test(v), "Nama arsip harus berakhiran .zip atau .tar.gz");
const body = z.discriminatedUnion("op", [
  z.object({ op: z.literal("rename"), path: p, to: p }),
  z.object({ op: z.literal("delete"), path: p }),
  z.object({ op: z.literal("mkdir"), path: p }),
  z.object({ op: z.literal("archive"), paths: z.array(p).min(1).max(500), to: archiveName }),
  z.object({ op: z.literal("extract"), path: p, to: p }),
]);

export const POST = route({ body }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  if (body.op === "extract") {
    // Cegah ekstrak ke daemon yang protokolnya berbeda (mis. node belum diperbarui).
    const info = await rpc<{ protocol: number; version: string }>(s.nodeId, "node.info", {}, 5000);
    if (info.protocol !== PROTOCOL_VERSION) {
      throw new HttpError(
        409,
        `Node perlu diperbarui: daemon v${info.version} (protokol ${info.protocol}), panel butuh protokol ${PROTOCOL_VERSION}. Pasang ulang daemon dari halaman Node.`,
        "node_outdated",
      );
    }
  }
  const r = await rpc(s.nodeId, `fs.${body.op}`, { serverId: s.id, ...body }, body.op === "extract" ? 15000 : 120000);
  await audit({ user, ip, req }, `server.file.${body.op}`, "server", s.id, {
    path: "path" in body ? body.path : undefined,
    to: body.op === "rename" || body.op === "archive" || body.op === "extract" ? body.to : undefined,
    count: "paths" in body ? body.paths.length : undefined,
  });
  return r;
});
