"use client";
import { KeyRound } from "lucide-react";
import * as React from "react";
import { CopyButton } from "@/components/copy-button";

/** Perintah pemasangan node (ditampilkan sebaris di halaman, bukan di dialog). */
export function NodeInstallPanel({ name, token, command, mins }: { name: string; token: string; command: string; mins: number }) {
  return (
    <div className="space-y-4 text-sm">
      <div>
        <h2 className="font-display text-lg font-semibold">Pasang node: {name}</h2>
        <p className="mt-1 text-muted">
          Jalankan perintah ini <b className="text-fg">sekali</b> di VPS node (Ubuntu/Debian, user dengan akses <code>sudo</code>). Kode berlaku {mins} menit dan hangus setelah dipakai.
        </p>
      </div>
      <div className="flex items-start justify-between gap-3 rounded-xl border border-fg/10 bg-black/40 p-3 font-mono text-xs text-emerald-300">
        <code className="break-all">{command}</code>
        <CopyButton text={command} />
      </div>
      <details className="rounded-xl border border-fg/10 p-3">
        <summary className="flex cursor-pointer items-center gap-2 text-muted">
          <KeyRound className="h-4 w-4" />
          Token node (untuk pemasangan manual)
        </summary>
        <div className="mt-3 flex items-center justify-between gap-3">
          <code className="break-all font-mono text-xs">{token}</code>
          <CopyButton text={token} />
        </div>
      </details>
      <p className="rounded-lg border border-amber-400/30 bg-amber-400/10 px-3 py-2 text-xs text-amber-300">
        Token hanya tampil sekali. Jika hilang, buat perintah pasang baru dari halaman Node (token lama langsung tidak berlaku).
      </p>
    </div>
  );
}
