import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";
import { isNodeOnline, rpc } from "@/lib/rpc";
import { checkValue, descSchema, envKeySchema, nameSchema } from "@/lib/schemas";
import { buildDaemonConfig, getServerFor, getStats, serverInclude, toDTO } from "@/lib/servers";

export const dynamic = "force-dynamic";

export const GET = route({}, async ({ params, user }) => {
  const s = await getServerFor(user!, params.id);
  const stats = await getStats([s.id]);
  return { server: await toDTO(s, user!, { stats: stats[s.id] }) };
});

const patch = z.object({
  name: nameSchema.optional(),
  description: descSchema,
  variables: z.record(envKeySchema, z.string().max(4096)).optional(),
  // hanya admin
  limits: z
    .object({
      memoryMb: z.number().int().min(0).max(4194304).refine((v) => v === 0 || v >= 64, "0 (tanpa batas) atau minimal 64"),
      swapMb: z.number().int().min(-1).max(4194304),
      cpuPercent: z.number().int().min(0).max(6400).refine((v) => v === 0 || v >= 5, "0 (tanpa batas) atau minimal 5"),
      diskMb: z.number().int().min(0).max(268435456).refine((v) => v === 0 || v >= 100, "0 (tanpa batas) atau minimal 100"),
    })
    .optional(),
});

export const PATCH = route({ body: patch }, async ({ body, params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  const admin = user!.role === "ADMIN";
  if (body.limits && !admin) throw new HttpError(403, "Hanya admin yang boleh mengubah batas resource", "forbidden");

  const changedVars: string[] = [];
  if (body.variables) {
    for (const [k, val] of Object.entries(body.variables)) {
      const ev = s.egg.variables.find((v) => v.envKey === k);
      if (!ev) throw new HttpError(400, `Variabel ${k} tidak dikenal`, "validation");
      if (!admin && !ev.userEditable) throw new HttpError(403, `Variabel ${ev.name} tidak boleh diubah`, "forbidden");
      const err = checkValue(ev.rules, val);
      if (err) throw new HttpError(400, `Variabel ${ev.name}: ${err}`, "validation");
      await prisma.serverVariable.upsert({
        where: { serverId_eggVariableId: { serverId: s.id, eggVariableId: ev.id } },
        update: { value: val },
        create: { serverId: s.id, eggVariableId: ev.id, value: val },
      });
      changedVars.push(k);
    }
  }
  await prisma.server.update({
    where: { id: s.id },
    data: {
      ...(body.name ? { name: body.name } : {}),
      ...(body.description !== undefined ? { description: body.description } : {}),
      ...(body.limits ?? {}),
    },
  });

  // sinkronkan ke daemon (jika offline, konfigurasi dikirim ulang otomatis saat server dijalankan)
  let synced = false;
  if (await isNodeOnline(s.nodeId)) {
    const fresh = await prisma.server.findUniqueOrThrow({ where: { id: s.id }, include: serverInclude });
    try {
      await rpc(s.nodeId, "server.sync", buildDaemonConfig(fresh));
      synced = true;
    } catch {
      synced = false;
    }
  }
  await audit({ user, ip, req }, "server.update", "server", s.id, { name: body.name, vars: changedVars, limits: body.limits });
  return { ok: true, synced };
});

export const DELETE = route({ auth: "admin" }, async ({ params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  const force = new URL(req.url).searchParams.get("force") === "1";
  if (await isNodeOnline(s.nodeId)) {
    await rpc(s.nodeId, "server.delete", { serverId: s.id }, 20000);
  } else if (!force) {
    throw new HttpError(503, "Node offline. Gunakan hapus paksa untuk menghapus data di panel saja (file di node tetap ada).", "node_offline");
  }
  await prisma.server.delete({ where: { id: s.id } });
  await audit({ user, ip, req }, "server.delete", "server", s.id, { name: s.name, force });
  return { ok: true };
});
