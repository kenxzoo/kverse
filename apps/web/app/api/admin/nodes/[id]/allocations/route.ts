import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route, uuid } from "@/lib/http";

export const dynamic = "force-dynamic";

const body = z
  .object({
    ip: z.string().ip(),
    portStart: z.number().int().min(1024).max(65535),
    portEnd: z.number().int().min(1024).max(65535),
    alias: z.string().trim().max(253).optional().nullable(),
  })
  .refine((v) => v.portEnd >= v.portStart && v.portEnd - v.portStart < 1000, "rentang port maksimal 1000");

export const GET = route({ auth: "admin" }, async ({ params, req }) => {
  const nodeId = uuid(params.id, "Node");
  const free = new URL(req.url).searchParams.get("free") === "1";
  const rows = await prisma.allocation.findMany({
    where: { nodeId, ...(free ? { serverId: null } : {}) },
    orderBy: [{ ip: "asc" }, { port: "asc" }],
    include: { server: { select: { id: true, name: true } } },
    take: 2000,
  });
  return { allocations: rows };
});

export const POST = route({ auth: "admin", body }, async ({ body, params, user, req, ip }) => {
  const nodeId = uuid(params.id, "Node");
  const data = [];
  for (let p = body.portStart; p <= body.portEnd; p++) data.push({ nodeId, ip: body.ip, port: p, alias: body.alias || null });
  const r = await prisma.allocation.createMany({ data, skipDuplicates: true });
  if (r.count === 0) throw new HttpError(409, "Semua port dalam rentang itu sudah ada", "conflict");
  await audit({ user, ip, req }, "allocation.create", "node", nodeId, { ip: body.ip, from: body.portStart, to: body.portEnd, count: r.count });
  return { created: r.count };
});
