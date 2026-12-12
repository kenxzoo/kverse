import { z } from "zod";

export const ruleSchema = z.object({
  type: z.enum(["string", "number", "boolean", "enum"]).default("string"),
  required: z.boolean().default(false),
  min: z.number().optional(),
  max: z.number().optional(),
  regex: z.string().max(300).optional(),
  options: z.array(z.string().max(100)).max(50).optional(),
});
export type Rules = z.infer<typeof ruleSchema>;

/** Validasi nilai variabel egg; mengembalikan pesan error atau null bila valid. */
export function checkValue(rulesJson: unknown, value: string): string | null {
  const r = ruleSchema.safeParse(rulesJson);
  const rules: Rules = r.success ? r.data : { type: "string", required: false };
  if (value.length > 4096 || value.includes("\0")) return "nilai terlalu panjang atau tidak valid";
  if (value === "") return rules.required ? "wajib diisi" : null;
  switch (rules.type) {
    case "number": {
      const n = Number(value);
      if (!Number.isFinite(n)) return "harus berupa angka";
      if (rules.min !== undefined && n < rules.min) return `minimal ${rules.min}`;
      if (rules.max !== undefined && n > rules.max) return `maksimal ${rules.max}`;
      break;
    }
    case "boolean":
      if (!["true", "false", "TRUE", "FALSE"].includes(value)) return "harus true atau false";
      break;
    case "enum":
      if (!rules.options?.includes(value)) return `harus salah satu dari: ${(rules.options ?? []).join(", ")}`;
      break;
    default:
      if (rules.min !== undefined && value.length < rules.min) return `minimal ${rules.min} karakter`;
      if (rules.max !== undefined && value.length > rules.max) return `maksimal ${rules.max} karakter`;
  }
  if (rules.regex) {
    try {
      if (!new RegExp(rules.regex).test(value)) return "format tidak sesuai";
    } catch {
      return "aturan regex rusak";
    }
  }
  return null;
}

export const emailSchema = z.string().trim().toLowerCase().email("email tidak valid").max(254);
export const usernameSchema = z
  .string()
  .trim()
  .regex(/^[A-Za-z0-9_.-]{3,32}$/, "3-32 karakter: huruf, angka, _ . -");
export const passwordSchema = z.string().min(12, "minimal 12 karakter").max(128, "maksimal 128 karakter");
export const uuidSchema = z.string().uuid();
export const nameSchema = z.string().trim().min(1, "wajib diisi").max(80);
export const descSchema = z.string().trim().max(300).optional().nullable();

export const envKeySchema = z.string().regex(/^[A-Z_][A-Z0-9_]{0,63}$/, "huruf besar, angka, underscore");

export const eggBodySchema = z.object({
  nestId: z.string().uuid().nullable().optional(),
  author: z.string().trim().max(120).nullable().optional(),
  name: nameSchema,
  description: descSchema,
  dockerImage: z.string().trim().regex(/^[a-zA-Z0-9][a-zA-Z0-9._/:@-]{0,254}$/, "nama image tidak valid"),
  startup: z.string().trim().min(1).max(4096),
  stopType: z.enum(["COMMAND", "SIGNAL"]),
  stopValue: z.string().trim().min(1).max(100),
  startupDoneRegex: z.string().max(300).optional().nullable(),
  installImage: z.string().trim().regex(/^[a-zA-Z0-9][a-zA-Z0-9._/:@-]{0,254}$/).optional().nullable().or(z.literal("")),
  installScript: z.string().max(65536).optional().nullable(),
  fileDenylist: z.array(z.string().trim().min(1).max(200)).max(50).default([]),
  variables: z
    .array(
      z.object({
        name: nameSchema,
        description: descSchema,
        envKey: envKeySchema,
        defaultValue: z.string().max(4096).default(""),
        rules: ruleSchema,
        userViewable: z.boolean().default(true),
        userEditable: z.boolean().default(false),
      }),
    )
    .max(50)
    .default([]),
});

const nodeShape = {
  name: nameSchema,
  description: descSchema,
  locationId: z.string().uuid(),
  memoryMb: z.number().int().min(128).max(16777216),
  memoryOverallocate: z.number().int().min(0).max(500),
  diskMb: z.number().int().min(512).max(268435456),
  diskOverallocate: z.number().int().min(0).max(500),
  uploadLimitMb: z.number().int().min(1).max(95),
};
export const nodeBody = z.object({
  ...nodeShape,
  memoryOverallocate: nodeShape.memoryOverallocate.default(0),
  diskOverallocate: nodeShape.diskOverallocate.default(0),
  uploadLimitMb: nodeShape.uploadLimitMb.default(95),
});
export const nodePatch = z.object(nodeShape).partial();
