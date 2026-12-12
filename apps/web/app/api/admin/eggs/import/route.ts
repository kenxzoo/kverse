import { prisma } from "@kenverse/db";
import { z } from "zod";
import { audit } from "@/lib/audit";
import { HttpError, mapDbError, route } from "@/lib/http";
import { ptdlToEgg } from "@/lib/ptdl";
import { eggBodySchema } from "@/lib/schemas";

export const dynamic = "force-dynamic";

// Impor egg format Pterodactyl (PTDL_v1/v2). JSON dikirim apa adanya lalu divalidasi di sini.
const importBody = z.object({ nestId: z.string().uuid().nullable().optional(), ptdl: z.unknown() });

export const POST = route({ auth: "admin", body: importBody }, async ({ body, user, req, ip }) => {
  let draft;
  try {
    draft = ptdlToEgg(body.ptdl);
  } catch (e) {
    throw new HttpError(400, e instanceof Error ? e.message : "JSON bukan format egg Pterodactyl", "bad_ptdl");
  }
  const parsed = eggBodySchema.safeParse({ ...draft, nestId: body.nestId ?? null });
  if (!parsed.success) {
    const issue = parsed.error.issues[0];
    const where = issue?.path.length ? ` (${issue.path.join(".")})` : "";
    throw new HttpError(400, `Egg tidak valid: ${issue?.message ?? "periksa isi JSON"}${where}`, "invalid");
  }
  const { variables, ...egg } = parsed.data;
  try {
    const e = await prisma.egg.create({
      data: {
        ...egg,
        installImage: egg.installImage || null,
        variables: { create: variables.map((v) => ({ ...v, rules: v.rules as object })) },
      },
    });
    await audit({ user, ip, req }, "egg.import", "egg", e.id, { name: e.name, format: "PTDL_v2", variables: variables.length });
    return { egg: { id: e.id, name: e.name } };
  } catch (e) {
    throw mapDbError(e);
  }
});
