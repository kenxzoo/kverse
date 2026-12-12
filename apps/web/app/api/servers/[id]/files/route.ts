import { route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

export const GET = route({}, async ({ params, user, req }) => {
  const s = await getServerFor(user!, params.id);
  const path = (new URL(req.url).searchParams.get("path") ?? "/").slice(0, 1024);
  return rpc(s.nodeId, "fs.list", { serverId: s.id, path });
});
