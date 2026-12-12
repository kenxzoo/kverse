import { randomBytes } from "node:crypto";
import { env } from "./env";
import { decryptSecret, encryptSecret, randomToken, sha256Hex } from "./crypto";
import { redis } from "./redis";

export function newNodeToken() {
  const tokenId = randomBytes(16).toString("hex");
  const secret = randomToken(32);
  return { tokenId, token: `${tokenId}.${secret}`, hash: sha256Hex(secret) };
}

const ENROLL_TTL = 900; // detik

/**
 * Kode pemasangan sekali pakai (15 menit). Token node disimpan terenkripsi di Redis
 * dan dihapus saat dipakai, sehingga perintah di riwayat shell tidak memuat token asli.
 */
export async function createEnrollCommand(nodeId: string, token: string): Promise<{ command: string; expiresInSec: number }> {
  const code = randomToken(24);
  await redis().set(`enroll:${sha256Hex(code)}`, encryptSecret(JSON.stringify({ nodeId, token })), "EX", ENROLL_TTL);
  return { command: `curl -fsSL ${env().origin}/api/install/node/${code} | sudo bash`, expiresInSec: ENROLL_TTL };
}

export async function consumeEnroll(code: string): Promise<{ nodeId: string; token: string } | null> {
  if (!/^[A-Za-z0-9_-]{20,64}$/.test(code)) return null;
  const blob = await redis().getdel(`enroll:${sha256Hex(code)}`);
  if (!blob) return null;
  try {
    return JSON.parse(decryptSecret(blob)) as { nodeId: string; token: string };
  } catch {
    return null;
  }
}
