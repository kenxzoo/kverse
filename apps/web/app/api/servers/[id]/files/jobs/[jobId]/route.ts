import { audit } from "@/lib/audit";
import { mapNodeError } from "@/lib/errors";
import { route, HttpError } from "@/lib/http";
import { rpc } from "@/lib/rpc";
import { getServerFor } from "@/lib/servers";

export const dynamic = "force-dynamic";

const JOB_ID = /^[a-f0-9]{24}$/;

function jobIdOf(params: Record<string, string>): string {
  if (!JOB_ID.test(params.jobId ?? "")) throw new HttpError(400, "ID operasi tidak valid", "invalid");
  return params.jobId;
}

// Status job ekstrak (dipolling oleh panel).
export const GET = route({}, async ({ params, user }) => {
  const s = await getServerFor(user!, params.id);
  const st = await rpc<Record<string, unknown> & { code?: string }>(s.nodeId, "fs.job", { serverId: s.id, jobId: jobIdOf(params) }, 5000);
  if (st.code) return { ...st, message: mapNodeError(st.code).message };
  return st;
});

// Batalkan job yang masih berjalan.
export const DELETE = route({}, async ({ params, user, req, ip }) => {
  const s = await getServerFor(user!, params.id);
  await rpc(s.nodeId, "fs.jobCancel", { serverId: s.id, jobId: jobIdOf(params) }, 5000);
  await audit({ user, ip, req }, "server.file.extract.cancel", "server", s.id, { jobId: params.jobId });
  return { ok: true };
});
