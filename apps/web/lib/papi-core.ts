// Logika murni untuk API kompatibel Pterodactyl (tanpa database, tanpa framework), supaya bisa diuji langsung.
// Jangan impor modul lain dari sini: file ini dijalankan oleh `node --experimental-strip-types --test`.

export const PAGE_DEFAULT = 50;
export const PAGE_MAX = 100;

/** Parameter ?page= dan ?per_page=. Nilai tidak valid dipakai default; per_page dibatasi 100. */
export function parsePagination(sp: URLSearchParams): { page: number; perPage: number } {
  const num = (v: string | null, d: number): number => {
    const n = Number.parseInt(v ?? "", 10);
    return Number.isFinite(n) && n > 0 ? n : d;
  };
  return { page: num(sp.get("page"), 1), perPage: Math.min(PAGE_MAX, num(sp.get("per_page"), PAGE_DEFAULT)) };
}

/** Objek meta.pagination seperti Pterodactyl. `links` dikosongkan: klien cukup memakai ?page=. */
export function pageMeta(total: number, page: number, perPage: number, count: number) {
  return {
    total,
    count,
    per_page: perPage,
    current_page: page,
    total_pages: Math.max(1, Math.ceil(total / perPage)),
    links: {},
  };
}

/** Pemetaan status HTTP ke kode error bergaya Pterodactyl. 409 (konflik) dikirim sebagai 422 seperti Pterodactyl. */
export function papiErrorFor(status: number): { status: number; code: string } {
  switch (status) {
    case 400: return { status, code: "BadRequestException" };
    case 401: return { status, code: "AuthenticationException" };
    case 403: return { status, code: "AuthorizationException" };
    case 404: return { status, code: "NotFoundHttpException" };
    case 405: return { status, code: "MethodNotAllowedHttpException" };
    case 409: return { status: 422, code: "ValidationException" };
    case 413: return { status, code: "RequestEntityTooLargeHttpException" };
    case 415: return { status, code: "UnsupportedMediaTypeHttpException" };
    case 429: return { status, code: "TooManyRequestsHttpException" };
    case 503: return { status, code: "ServiceUnavailableException" };
    case 504: return { status, code: "GatewayTimeoutException" };
    default: return { status: 500, code: "ServerErrorException" };
  }
}

/** ID angka dari path. Hanya digit positif; selain itu dianggap tidak ditemukan. */
export function parseId(raw: string): number | null {
  if (!/^\d{1,10}$/.test(raw)) return null;
  const n = Number(raw);
  return n > 0 ? n : null;
}

/** Sinyal power klien: body {"signal":"start"}. "action" juga diterima agar bot lama tidak rusak. */
export const POWER_SIGNALS = ["start", "stop", "restart", "kill"] as const;
export function parsePowerSignal(body: unknown): string | null {
  if (typeof body !== "object" || body === null) return null;
  const b = body as Record<string, unknown>;
  const v = b.signal ?? b.action;
  return typeof v === "string" && (POWER_SIGNALS as readonly string[]).includes(v) ? v : null;
}

/** Status server untuk klien, dalam huruf kecil seperti current_state Pterodactyl. */
export function clientState(status: string): string {
  return status.toLowerCase();
}

export interface PortRange {
  lo: number;
  hi: number;
}

/** Rentang port dari port_range Pterodactyl: "25565" atau "25565-25575". Melempar Error bila tidak valid. */
export function parsePortRanges(items: string[]): PortRange[] {
  return items.map((raw) => {
    const m = /^\s*(\d{1,5})(?:\s*-\s*(\d{1,5}))?\s*$/.exec(raw);
    if (!m) throw new Error(`"${raw}" tidak valid (contoh: 25565 atau 25565-25575)`);
    const lo = Number(m[1]);
    const hi = m[2] ? Number(m[2]) : lo;
    if (lo < 1 || hi > 65535 || lo > hi) throw new Error(`"${raw}" di luar 1-65535 atau rentang terbalik`);
    return { lo, hi };
  });
}

/** Port masuk rentang. Tanpa rentang berarti semua port diterima. */
export const portInRanges = (port: number, ranges: PortRange[]): boolean =>
  ranges.length === 0 || ranges.some((r) => port >= r.lo && port <= r.hi);

export interface DeployNode {
  id: string;
  locationExtId: number;
  maintenance: boolean;
  memFree: number;
  diskFree: number;
  /** alokasi yang belum dipakai server mana pun */
  allocs: { id: string; port: number }[];
}

/**
 * Pilih node dan alokasi untuk `deploy`. Node dicoba sesuai urutan yang diberikan (pemanggil mengurutkan).
 * Node dilewati bila maintenance, lokasinya tidak diminta, kapasitasnya kurang, atau tidak ada port yang cocok.
 */
export function pickDeployment(
  nodes: DeployNode[],
  q: { locations: number[]; memoryMb: number; diskMb: number; ranges: PortRange[] },
): { nodeId: string; allocationId: string } | null {
  for (const n of nodes) {
    if (n.maintenance) continue;
    if (!q.locations.includes(n.locationExtId)) continue;
    if (n.memFree < q.memoryMb || n.diskFree < q.diskMb) continue;
    const a = n.allocs.find((x) => portInRanges(x.port, q.ranges));
    if (a) return { nodeId: n.id, allocationId: a.id };
  }
  return null;
}

/**
 * Validasi limits dari permintaan, mengikuti Pterodactyl: 0 = tanpa batas (memori, disk, CPU);
 * swap -1 = swap tanpa batas, 0 = tanpa swap. Mengembalikan pesan error, atau null bila valid.
 */
export function limitsError(l: { memory: number; swap: number; disk: number; cpu: number }): string | null {
  if (l.memory !== 0 && (l.memory < 64 || l.memory > 4194304)) return "limits.memory: isi 0 (tanpa batas) atau 64 sampai 4194304 MB";
  if (l.swap < -1 || l.swap > 4194304) return "limits.swap: isi -1 (tanpa batas), 0 (tanpa swap), atau 1 sampai 4194304 MB";
  if (l.disk !== 0 && (l.disk < 100 || l.disk > 268435456)) return "limits.disk: isi 0 (tanpa batas) atau 100 sampai 268435456 MB";
  if (l.cpu !== 0 && (l.cpu < 5 || l.cpu > 6400)) return "limits.cpu: isi 0 (tanpa batas) atau 5 sampai 6400 (100 = 1 core)";
  return null;
}
