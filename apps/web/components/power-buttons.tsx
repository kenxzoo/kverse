"use client";
import { Play, RotateCw, Skull, Square } from "lucide-react";
import * as React from "react";
import { api } from "@/lib/client";
import type { Status } from "@/lib/types";
import { Button } from "./ui/button";
import { useToast } from "./ui/toast";

// Konvensi bahasa antarmuka: Mulai, Mulai ulang, Hentikan, Paksa berhenti (bahasa Indonesia di seluruh UI).
const LABEL = { start: "Mulai", restart: "Mulai ulang", stop: "Hentikan", kill: "Paksa berhenti" } as const;
const DONE = { start: "Perintah mulai dikirim", restart: "Perintah mulai ulang dikirim", stop: "Perintah hentikan dikirim", kill: "Server dihentikan paksa" } as const;

export function PowerButtons({ serverId, status, suspended, compact, onDone }: { serverId: string; status: Status; suspended?: boolean; compact?: boolean; onDone?: () => void }) {
  const toast = useToast();
  const [busy, setBusy] = React.useState<string | null>(null);
  const run = async (action: keyof typeof LABEL) => {
    setBusy(action);
    try {
      await api(`/api/servers/${serverId}/power`, { method: "POST", body: { action } });
      toast.success(DONE[action]);
      onDone?.();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal mengirim perintah");
    } finally {
      setBusy(null);
    }
  };
  const off = status === "OFFLINE" || status === "ERROR" || status === "INSTALL_FAILED";
  const on = status === "RUNNING" || status === "STARTING";
  const locked = status === "INSTALLING" || status === "STOPPING";
  const size = compact ? "icon" : "md";
  return (
    <div className="flex flex-wrap items-center gap-2">
      <Button variant="success" size={size} disabled={!off || locked || suspended} loading={busy === "start"} onClick={() => run("start")} aria-label={LABEL.start} title={LABEL.start}>
        <Play className="h-4 w-4" aria-hidden />{!compact && LABEL.start}
      </Button>
      <Button variant="outline" size={size} disabled={!on || locked || suspended} loading={busy === "restart"} onClick={() => run("restart")} aria-label={LABEL.restart} title={LABEL.restart}>
        <RotateCw className="h-4 w-4" aria-hidden />{!compact && LABEL.restart}
      </Button>
      <Button variant="outline" size={size} disabled={!on || locked} loading={busy === "stop"} onClick={() => run("stop")} aria-label={LABEL.stop} title={LABEL.stop}>
        <Square className="h-4 w-4" aria-hidden />{!compact && LABEL.stop}
      </Button>
      {!compact && (
        <Button variant="danger" size={size} disabled={off || status === "INSTALLING"} loading={busy === "kill"} onClick={() => run("kill")} aria-label={LABEL.kill} title={LABEL.kill}>
          <Skull className="h-4 w-4" aria-hidden />{LABEL.kill}
        </Button>
      )}
    </div>
  );
}
