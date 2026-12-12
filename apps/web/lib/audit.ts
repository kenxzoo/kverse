import { Prisma, prisma } from "@kenverse/db";
import type { User } from "@kenverse/db";

const SECRET_KEY = /pass|token|secret|code|key|totp/i;

function redact(m: Record<string, unknown> | undefined): Prisma.InputJsonValue | undefined {
  if (!m) return undefined;
  const out: Record<string, Prisma.InputJsonValue | null> = {};
  for (const [k, v] of Object.entries(m)) {
    if (SECRET_KEY.test(k)) continue; // rahasia tidak pernah masuk audit
    out[k] = typeof v === "string" ? v.slice(0, 300) : (v as Prisma.InputJsonValue | null) ?? null;
  }
  return out;
}

interface AuditCtx {
  user: User | null;
  ip: string;
  req: Request;
}

export async function audit(
  c: AuditCtx,
  action: string,
  targetType?: string,
  targetId?: string,
  metadata?: Record<string, unknown>,
  actorLabel?: string,
): Promise<void> {
  try {
    await prisma.auditLog.create({
      data: {
        actorId: c.user?.id ?? null,
        actorLabel: actorLabel ?? c.user?.username ?? "anon",
        action,
        targetType,
        targetId,
        metadata: redact(metadata),
        ip: c.ip,
        userAgent: c.req.headers.get("user-agent")?.slice(0, 255),
      },
    });
  } catch (e) {
    console.error("[audit] gagal menulis:", e instanceof Error ? e.message : "error");
  }
}
