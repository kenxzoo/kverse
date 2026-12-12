import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { mapDbError, route } from "@/lib/http";
import { createEnrollCommand, newNodeToken } from "@/lib/nodes";
import { redis } from "@/lib/redis";
import { nodeBody } from "@/lib/schemas";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "admin" }, async () => {
  const nodes = await prisma.node.findMany({
    orderBy: { name: "asc" },
    include: { location: true, _count: { select: { servers: true, allocations: true } } },
  });
  const usage = await prisma.server.groupBy({ by: ["nodeId"], _sum: { memoryMb: true, diskMb: true } });
  const out = [];
  for (const n of nodes) {
    const u = usage.find((x) => x.nodeId === n.id);
    out.push({
      id: n.id,
      name: n.name,
      description: n.description,
      location: n.location.short,
      locationId: n.locationId,
      memoryMb: n.memoryMb,
      memoryOverallocate: n.memoryOverallocate,
      diskMb: n.diskMb,
      diskOverallocate: n.diskOverallocate,
      uploadLimitMb: n.uploadLimitMb,
      usedMemoryMb: u?._sum.memoryMb ?? 0,
      usedDiskMb: u?._sum.diskMb ?? 0,
      servers: n._count.servers,
      allocations: n._count.allocations,
      daemonVersion: n.daemonVersion,
      lastSeenAt: n.lastSeenAt,
      online: (await redis().exists(`node:${n.id}:presence`)) === 1,
    });
  }
  return { nodes: out };
});

export const POST = route({ auth: "admin", body: nodeBody }, async ({ body, user, req, ip }) => {
  const t = newNodeToken();
  try {
    const n = await prisma.node.create({ data: { ...body, tokenId: t.tokenId, tokenHash: t.hash } });
    await audit({ user, ip, req }, "node.create", "node", n.id, { name: n.name });
    const enroll = await createEnrollCommand(n.id, t.token);
    // token ditampilkan SEKALI; setelah ini hanya hash yang tersimpan
    return { node: { id: n.id, name: n.name }, token: t.token, installCommand: enroll.command, expiresInSec: enroll.expiresInSec };
  } catch (e) {
    throw mapDbError(e);
  }
});
