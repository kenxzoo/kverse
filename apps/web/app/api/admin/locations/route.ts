import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { mapDbError, route } from "@/lib/http";
import { descSchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

const body = z.object({ short: z.string().trim().regex(/^[a-z0-9-]{2,32}$/, "huruf kecil, angka, strip (2-32)"), description: descSchema });

export const GET = route({ auth: "admin" }, async () => {
  const rows = await prisma.location.findMany({ orderBy: { short: "asc" }, include: { _count: { select: { nodes: true } } } });
  return { locations: rows };
});

export const POST = route({ auth: "admin", body }, async ({ body, user, req, ip }) => {
  try {
    const l = await prisma.location.create({ data: body });
    await audit({ user, ip, req }, "location.create", "location", l.id, { short: l.short });
    return { location: l };
  } catch (e) {
    throw mapDbError(e);
  }
});
