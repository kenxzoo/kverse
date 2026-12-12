import { clsx, type ClassValue } from "clsx";
import { twMerge } from "tailwind-merge";

export function cn(...inputs: ClassValue[]): string {
  return twMerge(clsx(inputs));
}

// Satu formatter untuk semua ukuran memori/disk di UI, supaya pemakaian dan batas
// memakai satuan yang sama (mis. "988 KB" dan "1 MB" tidak lagi dicampur).
export function formatBytes(n: number): string {
  if (!Number.isFinite(n) || n <= 0) return "0 B";
  const u = ["B", "KB", "MB", "GB", "TB"];
  const i = Math.min(Math.floor(Math.log(n) / Math.log(1024)), u.length - 1);
  const v = n / 1024 ** i;
  const digits = i === 0 || v >= 100 ? 0 : 1;
  return `${v.toFixed(digits)} ${u[i]}`;
}

// Nilai dalam MB (batas dari konfigurasi server/node).
export function formatMb(mb: number): string {
  return formatBytes(mb * 1048576);
}

/** Batas 0 berarti tanpa batas, seperti Pterodactyl. */
export function formatLimitMb(mb: number): string {
  return mb === 0 ? "Tanpa batas" : formatMb(mb);
}
