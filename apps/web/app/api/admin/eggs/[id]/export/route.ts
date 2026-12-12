import { prisma } from "@kenverse/db";
import { HttpError, route, uuid } from "@/lib/http";
import { eggToPtdl } from "@/lib/ptdl";

export const dynamic = "force-dynamic";

// Ekspor egg ke JSON PTDL_v2 (bisa diimpor ulang di Pterodactyl maupun kenverse).
export const GET = route({ auth: "admin" }, async ({ params }) => {
  const id = uuid(params.id, "Egg");
  const egg = await prisma.egg.findUnique({ where: { id }, include: { variables: { orderBy: { name: "asc" } } } });
  if (!egg) throw new HttpError(404, "Egg tidak ditemukan", "not_found");
  return eggToPtdl(egg);
});
