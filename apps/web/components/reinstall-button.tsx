"use client";
import { RotateCw } from "lucide-react";
import * as React from "react";
import { api } from "@/lib/client";
import { Button } from "./ui/button";
import { useToast } from "./ui/toast";

/** Dua langkah: klik pertama meminta konfirmasi, klik kedua benar-benar menjalankan install ulang. */
export function ReinstallButton({ serverId, disabled, onDone }: { serverId: string; disabled?: boolean; onDone?: () => void }) {
  const toast = useToast();
  const [armed, setArmed] = React.useState(false);
  const [busy, setBusy] = React.useState(false);
  React.useEffect(() => {
    if (!armed) return;
    const t = setTimeout(() => setArmed(false), 4000);
    return () => clearTimeout(t);
  }, [armed]);
  const go = async () => {
    if (!armed) {
      setArmed(true);
      return;
    }
    setBusy(true);
    try {
      await api(`/api/servers/${serverId}/reinstall`, { method: "POST" });
      toast.success("Install ulang dimulai");
      setArmed(false);
      onDone?.();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal memulai install ulang");
    } finally {
      setBusy(false);
    }
  };
  return (
    <Button variant={armed ? "danger" : "outline"} size="md" disabled={disabled} loading={busy} onClick={go} aria-label="Install ulang" title="Install ulang server (file dihapus)">
      <RotateCw className="h-4 w-4" aria-hidden />{armed ? "Klik lagi untuk konfirmasi" : "Install ulang"}
    </Button>
  );
}
