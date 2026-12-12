import { Redis } from "ioredis";
import { env } from "./env";

const g = globalThis as unknown as { __kvRedis?: Redis };

export function redis(): Redis {
  if (!g.__kvRedis) {
    g.__kvRedis = new Redis(env().REDIS_URL, { maxRetriesPerRequest: 2 });
    g.__kvRedis.on("error", (e: Error) => console.error("[redis]", e.message));
  }
  return g.__kvRedis;
}
