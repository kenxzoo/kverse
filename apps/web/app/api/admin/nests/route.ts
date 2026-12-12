import { prisma } from "@kenverse/db";
import { z } from "zod";
import { audit } from "@/lib/audit";
import { mapDbError, route } from "@/lib/http";

export const dynamic = "force-dynamic";

const nestBody = z.object({
  name: z.string().trim().min(2, "minimal 2 karakter").max(60),
  description: z.string().trim().max(300).nullable().optional(),
  author: z.string().trim().max(120).nullable().optional(),
});

export const GET = route({ auth: "admin" }, async () => {
  const nests = await prisma.nest.findMany({ orderBy: { name: "asc" }, include: { _count: { select: { eggs: true } } } });
  return { nests };
});

export const POST = route({ auth: "admin", body: nestBody }, async ({ body, user, req, ip }) => {
  try {
    const n = await prisma.nest.create({ data: { name: body.name, description: body.description || null, author: body.author || null } });
    await audit({ user, ip, req }, "nest.create", "nest", n.id, { name: n.name });
    return { nest: n };
  } catch (e) {
    throw mapDbError(e);
  }
});
