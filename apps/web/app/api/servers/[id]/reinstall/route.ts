import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { buildDaemonConfig, getServerFor, serverInclude } from "@/lib/servers";

export const dynamic = "force-dynamic";

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

/**
 * Install ulang: hapus container dan file server di daemon, lalu buat ulang dari konfigurasi di database.
 * Hanya memakai RPC yang sudah ada (server.delete dan server.create), jadi daemon di node tidak perlu diperbarui.
 */
export const POST = route({}, async ({ params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  if (s.suspended) throw new HttpError(403, "Server ditangguhkan admin. Aktifkan dulu sebelum install ulang.", "suspended");
  const fresh = await prisma.server.findUniqueOrThrow({ where: { id: s.id }, include: serverInclude });
  const cfg = buildDaemonConfig(fresh);
  await rpc(s.nodeId, "server.delete", { serverId: s.id });
  // daemon menghapus container dan file secara async, jadi create dicoba ulang sampai server lama benar-benar hilang
  let lastErr: unknown = null;
  for (let attempt = 0; attempt < 40; attempt++) {
    await sleep(1000);
    try {
      await rpc(s.nodeId, "server.create", cfg);
      lastErr = null;
      break;
    } catch (e) {
      lastErr = e;
      if (!(e instanceof Error && /sudah ada/i.test(e.message))) break;
    }
  }
  if (lastErr) {
    const why = lastErr instanceof Error ? lastErr.message : "error tidak diketahui";
    throw new HttpError(502, `Install ulang gagal di node: ${why}. Coba install ulang lagi.`, "reinstall_failed");
  }
  await audit({ user, ip, req }, "server.reinstall", "server", s.id, { name: s.name });
  return { ok: true };
});
