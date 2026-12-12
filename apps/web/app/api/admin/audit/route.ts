import { prisma } from "@kenverse/db";
import { route } from "@/lib/http";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "admin" }, async ({ req }) => {
  const sp = new URL(req.url).searchParams;
  const page = Math.max(1, Number(sp.get("page") ?? 1) || 1);
  const q = (sp.get("q") ?? "").slice(0, 60);
  const where = q ? { action: { contains: q } } : {};
  const [rows, total] = await Promise.all([
    prisma.auditLog.findMany({ where, orderBy: { id: "desc" }, skip: (page - 1) * 50, take: 50 }),
    prisma.auditLog.count({ where }),
  ]);
  return {
    total,
    page,
    logs: rows.map((r) => ({ ...r, id: String(r.id) })),
  };
});
