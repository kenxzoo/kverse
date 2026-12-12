// Pemeta error terpusat: kode mesin dari node/daemon → status HTTP dan pesan Indonesia.
// Modul ini murni (tanpa impor) supaya bisa dipakai di server maupun klien.

export interface MappedError {
  status: number;
  code: string;
  message: string;
}

const TABLE: Record<string, { status: number; message: string }> = {
  archive_invalid: { status: 422, message: "Arsip rusak atau tidak bisa dibaca." },
  unsupported_format: { status: 415, message: "Format belum didukung. Gunakan .zip, .tar, .tar.gz, atau .tgz." },
  archive_bomb: { status: 422, message: "Arsip ditolak karena rasio kompresinya mencurigakan." },
  disk_full: { status: 507, message: "Kuota disk server tidak cukup untuk operasi ini." },
  too_large: { status: 413, message: "Ukuran atau jumlah file melebihi batas." },
  denied: { status: 403, message: "Path ini dilindungi dan tidak bisa diubah." },
  exists: { status: 409, message: "Sudah ada file atau folder dengan nama itu." },
  is_dir: { status: 400, message: "Path ini adalah folder, bukan file." },
  escape: { status: 400, message: "Path berada di luar folder server." },
  not_found: { status: 404, message: "File, folder, atau operasi tidak ditemukan." },
  permission: { status: 403, message: "Izin ditolak oleh sistem file." },
  canceled: { status: 409, message: "Operasi dibatalkan." },
  busy: { status: 429, message: "Terlalu banyak operasi berjalan. Tunggu sebentar lalu coba lagi." },
  timeout: { status: 504, message: "Operasi melewati batas waktu." },
  invalid: { status: 400, message: "Data permintaan tidak valid." },
  unknown_request: { status: 409, message: "Node perlu diperbarui: daemon di node belum mendukung operasi ini. Pasang ulang daemon dari halaman Node." },
  node_outdated: { status: 409, message: "Node perlu diperbarui: versi daemon tidak cocok dengan panel. Pasang ulang daemon dari halaman Node." },
  node_offline: { status: 503, message: "Node sedang offline." },
  internal: { status: 502, message: "Terjadi kesalahan pada node." },
};

/** Memetakan kode dari node. Kode tak dikenal memakai pesan umum (pesan mentah tidak diteruskan). */
export function mapNodeError(code: string | undefined | null): MappedError {
  const key = code && TABLE[code] ? code : "internal";
  const e = TABLE[key];
  return { status: e.status, code: key, message: e.message };
}
