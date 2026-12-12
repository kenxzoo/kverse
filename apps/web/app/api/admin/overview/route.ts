import { prisma } from "@kenverse/db";
import { route } from "@/lib/http";
import { redis } from "@/lib/redis";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "admin" }, async () => {
  const [users, servers, nodes, eggs, byStatus] = await Promise.all([
    prisma.user.count(),
    prisma.server.count(),
    prisma.node.findMany({ select: { id: true } }),
    prisma.egg.count(),
    prisma.server.groupBy({ by: ["status"], _count: true }),
  ]);
  let online = 0;
  for (const n of nodes) if ((await redis().exists(`node:${n.id}:presence`)) === 1) online++;
  return {
    users,
    servers,
    eggs,
    nodes: nodes.length,
    nodesOnline: online,
    byStatus: Object.fromEntries(byStatus.map((r) => [r.status, r._count])),
  };
});
