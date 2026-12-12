import { audit } from "@/lib/audit";
import { HttpError, route } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

const CHUNK_MAX = 1024 * 1024 + 1024;

/**
 * Unggah per potongan (<= 1 MB) supaya tidak terkena batas body Cloudflare.
 * Query: path, offset, size (total), last=1 pada potongan terakhir.
 */
export const POST = route({ raw: true, limit: { key: "upload", max: 600, windowSec: 60 } }, async ({ params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  const q = new URL(req.url).searchParams;
  const path = (q.get("path") ?? "").slice(0, 1024);
  const offset = Number(q.get("offset") ?? NaN);
  const size = Number(q.get("size") ?? NaN);
  const last = q.get("last") === "1";
  if (!path || !Number.isInteger(offset) || offset < 0 || !Number.isFinite(size) || size < 0) {
    throw new HttpError(400, "Parameter unggahan tidak valid", "validation");
  }
  const limitBytes = s.node.uploadLimitMb * 1024 * 1024;
  if (size > limitBytes) throw new HttpError(413, `Ukuran file melebihi batas ${s.node.uploadLimitMb} MB`, "too_large");
  const buf = Buffer.from(await req.arrayBuffer());
  if (buf.length > CHUNK_MAX) throw new HttpError(413, "Potongan terlalu besar", "too_large");
  if (offset + buf.length > size) throw new HttpError(400, "Potongan melebihi ukuran yang dideklarasikan", "validation");
  const r = await rpc(s.nodeId, "fs.upload", { serverId: s.id, path, offset, last, data: buf.toString("base64") }, 30000);
  if (last) await audit({ user, ip, req }, "server.file.upload", "server", s.id, { path, bytes: size });
  return r;
});
