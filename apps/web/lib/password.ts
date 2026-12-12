import { randomBytes } from "node:crypto";
import { argon2id, argon2Verify } from "hash-wasm";

// Parameter argon2id (OWASP): m=19 MiB, t=2, p=1. Sama dengan scripts/create-admin.mjs.
export async function hashPassword(password: string): Promise<string> {
  return argon2id({
    password,
    salt: randomBytes(16),
    parallelism: 1,
    iterations: 2,
    memorySize: 19456,
    hashLength: 32,
    outputType: "encoded",
  });
}

export async function verifyPassword(password: string, hash: string): Promise<boolean> {
  try {
    return await argon2Verify({ password, hash });
  } catch {
    return false;
  }
}

let dummy: Promise<string> | null = null;
/** Hash palsu untuk menyamakan waktu respons saat user tidak ada. */
export function dummyHash(): Promise<string> {
  dummy ??= hashPassword("kenverse-dummy-password");
  return dummy;
}
