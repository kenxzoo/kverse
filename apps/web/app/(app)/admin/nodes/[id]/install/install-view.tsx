"use client";
import * as React from "react";
import { FormPage } from "@/components/form-page";
import { NodeInstallPanel } from "@/components/node-install-panel";
import { Button } from "@/components/ui/button";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

/** Halaman "Perintah pasang": membuat token baru untuk node yang sudah ada. */
export function NodeInstallView({ id }: { id: string }) {
  const toast = useToast();
  const nodes = useApi<{ nodes: { id: string; name: string }[] }>("/api/admin/nodes");
  const name = nodes.data?.nodes.find((n) => n.id === id)?.name ?? "";
  const [out, setOut] = React.useState<null | { name: string; token: string; command: string; mins: number }>(null);
  const [busy, setBusy] = React.useState(false);

  const make = async () => {
    setBusy(true);
    try {
      const r = await api<{ token: string; installCommand: string; expiresInSec: number }>(`/api/admin/nodes/${id}/token`, { method: "POST" });
      setOut({ name, token: r.token, command: r.installCommand, mins: Math.round(r.expiresInSec / 60) });
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal membuat token");
    } finally {
      setBusy(false);
    }
  };

  return (
    <FormPage title="Perintah pasang" subtitle="Buat perintah pemasangan baru untuk VPS node ini. Token lama otomatis tidak berlaku." back={{ href: "/admin/nodes", label: "Kembali ke daftar node" }}>
      {out ? (
        <NodeInstallPanel {...out} />
      ) : (
        <div className="space-y-4 text-sm text-muted">
          <p>Perintah ini akan membuat token sekali pakai (berlaku 15 menit). Token asli tidak disimpan di panel dan tidak tampil lagi setelah halaman ini ditinggalkan.</p>
          <Button variant="primary" loading={busy} onClick={() => void make()}>Buat perintah pasang</Button>
        </div>
      )}
    </FormPage>
  );
}
