import { randomBytes } from "node:crypto";
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route } from "@/lib/http";
import { redis } from "@/lib/redis";
import { rpc } from "@/lib/rpc";
import { checkValue, descSchema, envKeySchema, nameSchema } from "@/lib/schemas";
import { buildDaemonConfig, getStats, serverInclude, toDTO } from "@/lib/servers";

export const dynamic = "force-dynamic";

export const GET = route({}, async ({ user, req }) => {
  // scope=mine: hanya server milik sendiri (admin sekalipun). Tanpa scope: admin melihat semua server.
  const scope = new URL(req.url).searchParams.get("scope");
  const all = user!.role === "ADMIN" && scope !== "mine";
  const rows = await prisma.server.findMany({
    where: all ? {} : { ownerId: user!.id },
    include: serverInclude,
    orderBy: { createdAt: "desc" },
  });
  const stats = await getStats(rows.map((r) => r.id));
  const online = new Map<string, boolean>();
  for (const nid of new Set(rows.map((r) => r.nodeId))) online.set(nid, (await redis().exists(`node:${nid}:presence`)) === 1);
  const servers = await Promise.all(rows.map((r) => toDTO(r, user!, { stats: stats[r.id], online: online.get(r.nodeId) })));
  return { servers };
});

const body = z.object({
  name: nameSchema,
  description: descSchema,
  ownerId: z.string().uuid(),
  nodeId: z.string().uuid(),
  eggId: z.string().uuid(),
  allocationId: z.string().uuid(),
  memoryMb: z.number().int().min(0).max(4194304).refine((v) => v === 0 || v >= 64, "0 (tanpa batas) atau minimal 64"),
  swapMb: z.number().int().min(-1).max(4194304).default(0),
  cpuPercent: z.number().int().min(0).max(6400).refine((v) => v === 0 || v >= 5, "0 (tanpa batas) atau minimal 5"),
  diskMb: z.number().int().min(0).max(268435456).refine((v) => v === 0 || v >= 100, "0 (tanpa batas) atau minimal 100"),
  variables: z.record(envKeySchema, z.string().max(4096)).default({}),
});

export const POST = route({ auth: "admin", body }, async ({ body, user, req, ip }) => {
  const [node, egg, owner, alloc] = await Promise.all([
    prisma.node.findUnique({ where: { id: body.nodeId } }),
    prisma.egg.findUnique({ where: { id: body.eggId }, include: { variables: true } }),
    prisma.user.findUnique({ where: { id: body.ownerId } }),
    prisma.allocation.findUnique({ where: { id: body.allocationId } }),
  ]);
  if (!node) throw new HttpError(404, "Node tidak ditemukan", "not_found");
  if (!egg) throw new HttpError(404, "Egg tidak ditemukan", "not_found");
  if (!owner) throw new HttpError(404, "Pemilik tidak ditemukan", "not_found");
  if (!alloc || alloc.nodeId !== node.id || alloc.serverId) throw new HttpError(409, "Alokasi tidak tersedia di node ini", "conflict");
  if (node.maintenance) throw new HttpError(409, "Node sedang maintenance", "conflict");

  // kapasitas node (dengan overallocate)
  const used = await prisma.server.aggregate({ where: { nodeId: node.id }, _sum: { memoryMb: true, diskMb: true } });
  const memCap = Math.floor((node.memoryMb * (100 + node.memoryOverallocate)) / 100);
  const diskCap = Math.floor((node.diskMb * (100 + node.diskOverallocate)) / 100);
  if ((used._sum.memoryMb ?? 0) + body.memoryMb > memCap) throw new HttpError(409, `Memori node tidak cukup (kapasitas ${memCap} MB)`, "capacity");
  if ((used._sum.diskMb ?? 0) + body.diskMb > diskCap) throw new HttpError(409, `Disk node tidak cukup (kapasitas ${diskCap} MB)`, "capacity");

  // validasi variabel egg
  const values: { eggVariableId: string; value: string }[] = [];
  for (const v of egg.variables) {
    const val = body.variables[v.envKey] ?? v.defaultValue;
    const err = checkValue(v.rules, val);
    if (err) throw new HttpError(400, `Variabel ${v.name}: ${err}`, "validation");
    values.push({ eggVariableId: v.id, value: val });
  }
  for (const k of Object.keys(body.variables)) {
    if (!egg.variables.some((v) => v.envKey === k)) throw new HttpError(400, `Variabel ${k} tidak dikenal oleh egg`, "validation");
  }

  let created = null;
  for (let i = 0; i < 5 && !created; i++) {
    try {
      created = await prisma.$transaction(async (tx) => {
        const s = await tx.server.create({
          data: {
            shortId: randomBytes(4).toString("hex"),
            name: body.name,
            description: body.description ?? null,
            ownerId: owner.id,
            nodeId: node.id,
            eggId: egg.id,
            memoryMb: body.memoryMb,
            swapMb: body.swapMb,
            cpuPercent: body.cpuPercent,
            diskMb: body.diskMb,
            primaryAllocationId: alloc.id,
            variables: { create: values },
          },
        });
        const claimed = await tx.allocation.updateMany({ where: { id: alloc.id, serverId: null }, data: { serverId: s.id } });
        if (claimed.count !== 1) throw new HttpError(409, "Alokasi baru saja dipakai server lain", "conflict");
        return s;
      });
    } catch (e) {
      if ((e as { code?: string }).code === "P2002" && i < 4 && !(await prisma.allocation.findFirst({ where: { id: alloc.id, serverId: { not: null } } }))) continue;
      throw mapDbError(e);
    }
  }
  if (!created) throw new HttpError(500, "Gagal membuat server", "internal");

  const full = await prisma.server.findUniqueOrThrow({ where: { id: created.id }, include: serverInclude });
  try {
    await rpc(node.id, "server.create", buildDaemonConfig(full), 20000);
  } catch (e) {
    // batalkan: hapus baris DB agar alokasi bebas lagi
    await prisma.server.delete({ where: { id: created.id } }).catch(() => undefined);
    throw e;
  }
  await audit({ user, ip, req }, "server.create", "server", created.id, { name: body.name, node: node.name, egg: egg.name });
  return { server: { id: created.id } };
});
