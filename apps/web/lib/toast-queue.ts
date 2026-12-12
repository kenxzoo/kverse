// Antrean toast murni: dedupe pesan yang sama selagi masih tampil, dan batas jumlah tampil.
// Tanpa dependensi UI agar bisa diuji langsung.

export type ToastKind = "success" | "error" | "info";

export interface ToastItem {
  id: number;
  kind: ToastKind;
  text: string;
}

export const MAX_VISIBLE = 3;

/** Lama tampil sebelum hilang otomatis; error tampil lebih lama. */
export const DISMISS_MS: Record<ToastKind, number> = { success: 3500, info: 3500, error: 6000 };

export interface PushResult {
  items: ToastItem[];
  /** id toast yang ditampilkan (baru, atau yang sudah ada bila pesan sama) */
  id: number;
  /** false bila pesan sama sudah tampil dan hanya diperpanjang */
  created: boolean;
}

/**
 * Menambah toast. Bila jenis + teks yang sama masih tampil, tidak ditambahkan lagi:
 * toast yang ada dipakai ulang (pemanggil mengatur ulang timer hilangnya).
 * Bila lebih dari MAX_VISIBLE, toast paling lama dibuang.
 */
export function pushToast(items: ToastItem[], kind: ToastKind, text: string, nextId: number): PushResult {
  const dup = items.find((t) => t.kind === kind && t.text === text);
  if (dup) return { items, id: dup.id, created: false };
  const next = [...items, { id: nextId, kind, text }];
  return { items: next.slice(-MAX_VISIBLE), id: nextId, created: true };
}
