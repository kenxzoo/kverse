import { z } from "zod";
import { audit } from "@/lib/audit";
import { route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

export const GET = route({}, async ({ params, user, req }) => {
  const s = await getServerFor(user!, params.id);
  const path = (new URL(req.url).searchParams.get("path") ?? "").slice(0, 1024);
  return rpc(s.nodeId, "fs.read", { serverId: s.id, path });
});

const body = z.object({ path: z.string().min(1).max(1024), content: z.string().max(5 * 1024 * 1024) });

export const PUT = route({ body }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  const r = await rpc(s.nodeId, "fs.write", { serverId: s.id, path: body.path, content: body.content }, 30000);
  await audit({ user, ip, req }, "server.file.write", "server", s.id, { path: body.path, bytes: body.content.length });
  return r;
});
