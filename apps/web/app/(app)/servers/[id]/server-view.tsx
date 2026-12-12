"use client";
import { ArrowLeft, FolderOpen, HardDrive, Settings2, SquareTerminal } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { CopyButton } from "@/components/copy-button";
import { PowerButtons } from "@/components/power-buttons";
import { ReinstallButton } from "@/components/reinstall-button";
import { SuspendButton } from "@/components/suspend-button";
import { useUser } from "@/components/user-context";
import { Card, Skeleton } from "@/components/ui/card";
import { StatusBadge } from "@/components/ui/status-badge";
import { Tabs } from "@/components/ui/tabs";
import { useApi } from "@/lib/client";
import type { ServerDTO, Status } from "@/lib/types";
import { ConsoleTab } from "./console-tab";
import { FilesTab } from "./files-tab";
import { SettingsTab } from "./settings-tab";

export function ServerView({ id }: { id: string }) {
  const { data, error, loading, reload } = useApi<{ server: ServerDTO }>(`/api/servers/${id}`, 5000);
  const [tab, setTab] = React.useState("console");
  // Status dari WebSocket. Komponen anak TIDAK di-unmount saat refresh 5 detik,
  // sehingga fokus kolom ketik console tidak hilang.
  const [wsStatus, setWsStatus] = React.useState<Status | null>(null);
  const isAdmin = useUser().role === "ADMIN";

  if (loading && !data) return <div className="space-y-4"><Skeleton className="h-20" /><Skeleton className="h-[420px]" /></div>;
  if (error || !data) return <Card className="p-6 text-red-400">{error ?? "Server tidak ditemukan"} <Link href="/dashboard" className="underline">Kembali</Link></Card>;
  const s = data.server;
  const status = wsStatus ?? s.status;

  return (
    <div className="space-y-5">
      <Link href="/dashboard" className="inline-flex items-center gap-1.5 text-sm text-muted hover:text-fg"><ArrowLeft className="h-4 w-4" />Dashboard</Link>
      <Card className="flex flex-col gap-4 p-4 sm:flex-row sm:flex-wrap sm:items-center sm:justify-between sm:p-5">
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-3">
            <h1 className="truncate font-display text-xl font-bold sm:text-2xl">{s.name}</h1>
            <StatusBadge status={status} />
            {s.suspended && <span className="rounded-full border border-red-400/30 bg-red-400/10 px-2 py-0.5 text-xs text-red-400">Ditangguhkan</span>}
          </div>
          <div className="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1 text-xs text-muted">
            <span>{s.egg.name}</span><span>·</span>
            <span className="inline-flex items-center gap-1"><HardDrive className="h-3 w-3" />{s.node.name}{!s.node.online && <span className="text-amber-300"> (offline)</span>}</span>
            {s.address && <span className="inline-flex items-center gap-2 font-mono text-fg/80">{s.address.host}:{s.address.port}<CopyButton text={`${s.address.host}:${s.address.port}`} /></span>}
          </div>
        </div>
        <PowerButtons serverId={s.id} status={status} suspended={s.suspended} onDone={() => setTimeout(() => void reload(), 1500)} />
      </Card>
      <div className="flex flex-wrap items-center gap-2">
        <ReinstallButton serverId={s.id} disabled={s.suspended} onDone={() => setTimeout(() => void reload(), 1500)} />
        {isAdmin && <SuspendButton serverId={s.id} suspended={s.suspended} onDone={() => void reload()} />}
      </div>
      {s.suspended && (
        <div className="rounded-2xl border border-red-400/30 bg-red-400/10 p-4 text-sm text-red-300">
          Server ini ditangguhkan admin. Tidak bisa dinyalakan sampai diaktifkan kembali{isAdmin ? " (klik Aktifkan di atas)." : ". Hubungi admin."}
        </div>
      )}

      <div className="-mx-4 overflow-x-auto px-4 sm:mx-0 sm:px-0">
        <Tabs id="server" value={tab} onChange={setTab} tabs={[
          { key: "console", label: "Konsol", icon: <SquareTerminal className="h-4 w-4" /> },
          { key: "files", label: "File", icon: <FolderOpen className="h-4 w-4" /> },
          { key: "settings", label: "Pengaturan", icon: <Settings2 className="h-4 w-4" /> },
        ]} />
      </div>

      <div className={tab === "console" ? "" : "hidden"}><ConsoleTab server={s} status={status} onStatus={setWsStatus} /></div>
      {tab === "files" && <FilesTab serverId={s.id} />}
      {tab === "settings" && <SettingsTab server={s} onSaved={() => void reload()} />}
    </div>
  );
}
