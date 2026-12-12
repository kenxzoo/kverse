"use client";
import { Ban, ShieldCheck } from "lucide-react";
import * as React from "react";
import { api } from "@/lib/client";
import { Button } from "./ui/button";
import { useToast } from "./ui/toast";

/** Khusus admin: tangguhkan server (dimatikan dan tidak bisa dinyalakan pengguna) atau aktifkan kembali. */
export function SuspendButton({ serverId, suspended, compact, onDone }: { serverId: string; suspended: boolean; compact?: boolean; onDone?: () => void }) {
  const toast = useToast();
  const [busy, setBusy] = React.useState(false);
  const toggle = async () => {
    setBusy(true);
    try {
      await api(`/api/admin/servers/${serverId}/suspend`, { method: "POST", body: { suspended: !suspended } });
      toast.success(suspended ? "Server diaktifkan kembali" : "Server ditangguhkan");
      onDone?.();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal mengubah status server");
    } finally {
      setBusy(false);
    }
  };
  const label = suspended ? "Aktifkan" : "Tangguhkan";
  return (
    <Button variant={suspended ? "outline" : "danger"} size={compact ? "sm" : "md"} loading={busy} onClick={toggle} aria-label={`${label} server`} title={`${label} server`}>
      {suspended ? <ShieldCheck className="h-4 w-4" aria-hidden /> : <Ban className="h-4 w-4" aria-hidden />}{label}
    </Button>
  );
}
