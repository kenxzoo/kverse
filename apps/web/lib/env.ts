import { z } from "zod";

const schema = z.object({
  APP_URL: z.string().url(),
  AUTH_SECRET: z.string().min(32),
  ENCRYPTION_KEY: z.string().regex(/^[0-9a-fA-F]{64}$/, "ENCRYPTION_KEY harus 64 karakter hex"),
  WS_JWT_SECRET: z.string().min(32),
  REDIS_URL: z.string().min(1),
  ALLOW_REGISTRATION: z.string().optional(),
  TRUST_PROXY_HOPS: z.coerce.number().int().min(0).max(5).default(1),
  DAEMON_BIN_DIR: z.string().default("/app/daemon-bin"),
});

export interface AppEnv extends z.infer<typeof schema> {
  allowRegistration: boolean;
  secure: boolean;
  origin: string;
}

let cached: AppEnv | null = null;

/** Dibaca lazy supaya `next build` tidak butuh env runtime. */
export function env(): AppEnv {
  if (!cached) {
    const r = schema.safeParse(process.env);
    if (!r.success) {
      throw new Error("Konfigurasi env tidak valid: " + r.error.issues.map((i) => i.path.join(".")).join(", "));
    }
    cached = {
      ...r.data,
      allowRegistration: r.data.ALLOW_REGISTRATION === "true",
      secure: r.data.APP_URL.startsWith("https://"),
      origin: new URL(r.data.APP_URL).origin,
    };
  }
  return cached;
}
