import { createHash, randomBytes } from "node:crypto";

// Logika API key yang murni (tanpa database) supaya bisa diuji langsung.
//
// Format token: "kenverse_" + 32 karakter base62 acak, contoh: kenverse_Ab3dE...
// Bentuknya sama seperti key Pterodactyl (ptla_/ptlc_), hanya awalannya yang berbeda.
// Token asli hanya ditampilkan sekali saat dibuat. Database hanya menyimpan SHA-256-nya.

export const KEY_PREFIX = "kenverse_";
export const KEY_SECRET_LEN = 32;
const KEY_RE = /^kenverse_[A-Za-z0-9]{32}$/;
const ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";

export type KeyKind = "PLTA" | "PLTC";
export type Level = "none" | "read" | "write";
export type Need = "read" | "write";
export const LEVELS: readonly Level[] = ["none", "read", "write"];

/**
 * Katalog izin: resource -> level yang boleh dipilih.
 * PLTA (application): akses admin. PLTC (client): akses ke server milik pemilik key.
 * Hanya resource yang benar-benar punya endpoint di /api/application atau /api/client yang didaftarkan di sini.
 */
export const CATALOG: Record<KeyKind, Record<string, readonly Level[]>> = {
  PLTA: {
    servers: ["none", "read", "write"],
    nodes: ["none", "read"],
    locations: ["none", "read"],
    nests: ["none", "read"],
    eggs: ["none", "read"],
    users: ["none", "read", "write"],
  },
  PLTC: {
    servers: ["none", "read"],
    power: ["none", "write"],
  },
};

const has = (o: object, k: string): boolean => Object.prototype.hasOwnProperty.call(o, k);

/** Buat token baru. `bytes` bisa diganti untuk tes; default memakai crypto acak. */
export function generateToken(bytes: (n: number) => Uint8Array = (n) => randomBytes(n)): string {
  let out = "";
  while (out.length < KEY_SECRET_LEN) {
    for (const b of bytes(KEY_SECRET_LEN)) {
      // rejection sampling: 248 = 62 * 4, membuang nilai yang membuat distribusi bias
      if (b < 248 && out.length < KEY_SECRET_LEN) out += ALPHABET[b % 62];
    }
  }
  return KEY_PREFIX + out;
}

export const isWellFormed = (token: string): boolean => KEY_RE.test(token);

export const hashToken = (token: string): string => createHash("sha256").update(token).digest("hex");

/** Awalan untuk tampilan di panel dan log. Bukan rahasia lengkap. */
export const displayPrefix = (token: string): string => token.slice(0, KEY_PREFIX.length + 6);

/** Ambil token dari header "Authorization: Bearer <token>". */
export function parseBearer(header: string | null | undefined): string | null {
  if (!header) return null;
  const m = /^Bearer\s+(\S+)\s*$/i.exec(header);
  return m ? m[1] : null;
}

export type PermResult = { ok: true; perms: Record<string, Level> } | { ok: false; message: string };

/**
 * Validasi izin dari input. Resource yang tidak disebut dianggap "none".
 * Menolak resource tak dikenal, level tak dikenal, dan level yang tidak tersedia untuk resource itu.
 */
export function validatePermissions(kind: KeyKind, input: unknown): PermResult {
  if (typeof input !== "object" || input === null || Array.isArray(input)) {
    return { ok: false, message: "izin harus berupa objek" };
  }
  const cat = CATALOG[kind];
  const src = input as Record<string, unknown>;
  for (const k of Object.keys(src)) {
    if (!has(cat, k)) return { ok: false, message: `resource "${k}" tidak dikenal untuk ${kind}` };
  }
  const perms: Record<string, Level> = {};
  for (const r of Object.keys(cat)) {
    const v = has(src, r) ? src[r] : "none";
    if (typeof v !== "string" || !(LEVELS as readonly string[]).includes(v)) {
      return { ok: false, message: `level "${String(v)}" tidak valid untuk ${r}` };
    }
    if (!cat[r].includes(v as Level)) {
      return { ok: false, message: `level "${v}" tidak tersedia untuk ${r}` };
    }
    perms[r] = v as Level;
  }
  return { ok: true, perms };
}

/** Apakah izin tersimpan mengizinkan aksi `need` pada `resource`. write > read > none. */
export function allows(perms: unknown, resource: string, need: Need): boolean {
  const p = typeof perms === "object" && perms !== null ? (perms as Record<string, unknown>) : {};
  const lvl = has(p, resource) ? p[resource] : "none";
  if (need === "read") return lvl === "read" || lvl === "write";
  return lvl === "write";
}
