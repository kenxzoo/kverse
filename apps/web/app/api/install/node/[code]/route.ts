import { NextResponse } from "next/server";
import { HttpError, rateLimit, route } from "@/lib/http";
import { buildNodeInstallScript, daemonBinary } from "@/lib/installScript";
import { consumeEnroll } from "@/lib/nodes";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";

export const dynamic = "force-dynamic";

/** Publik tetapi dilindungi kode sekali pakai (15 menit). Mengembalikan skrip bash. */
export const GET = route({ auth: "none", limit: { key: "install", max: 20, windowSec: 60 } }, async ({ params, req, ip }) => {
  const bin = { amd64: await daemonBinary("amd64"), arm64: await daemonBinary("arm64") };
  if (!bin.amd64 && !bin.arm64) {
    throw new HttpError(503, "Binary daemon tidak tersedia di panel (build daemon gagal). Jalankan: kenverse doctor", "no_daemon");
  }
  await rateLimit(`install-code:${ip}`, 30, 600);
  const e = await consumeEnroll(params.code);
  if (!e) throw new HttpError(404, "Kode pemasangan tidak valid atau sudah dipakai/kedaluwarsa. Buat ulang dari panel.", "not_found");
  const node = await prisma.node.findUnique({ where: { id: e.nodeId }, select: { name: true } });
  await audit({ user: null, ip, req }, "node.install.script", "node", e.nodeId, { node: node?.name }, "installer");
  const script = buildNodeInstallScript(e.token, { amd64: bin.amd64?.sha ?? "", arm64: bin.arm64?.sha ?? "" });
  return new NextResponse(script, { headers: { "content-type": "text/x-shellscript; charset=utf-8", "cache-control": "no-store" } });
});
