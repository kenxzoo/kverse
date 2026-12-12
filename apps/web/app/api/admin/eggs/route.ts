import { prisma } from "@kenverse/db";
import { audit } from "@/lib/audit";
import { mapDbError, route } from "@/lib/http";
import { eggBodySchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "admin" }, async () => {
  const eggs = await prisma.egg.findMany({
    orderBy: [{ nest: { name: "asc" } }, { name: "asc" }],
    include: { nest: { select: { id: true, extId: true, name: true } }, variables: { orderBy: { name: "asc" } }, _count: { select: { servers: true } } },
  });
  return { eggs };
});

export const POST = route({ auth: "admin", body: eggBodySchema }, async ({ body, user, req, ip }) => {
  const { variables, ...egg } = body;
  try {
    const e = await prisma.egg.create({
      data: {
        ...egg,
        installImage: egg.installImage || null,
        variables: { create: variables.map((v) => ({ ...v, rules: v.rules as object })) },
      },
    });
    await audit({ user, ip, req }, "egg.create", "egg", e.id, { name: e.name });
    return { egg: e };
  } catch (e) {
    throw mapDbError(e);
  }
});
