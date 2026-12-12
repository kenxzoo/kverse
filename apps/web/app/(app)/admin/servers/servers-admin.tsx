"use client";
import { Plus, Server as ServerIcon } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { PowerButtons } from "@/components/power-buttons";
import { SuspendButton } from "@/components/suspend-button";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { StatusBadge } from "@/components/ui/status-badge";
import { useApi } from "@/lib/client";
import type { ServerDTO } from "@/lib/types";
import { formatMb, formatLimitMb } from "@/lib/utils";

export function ServersAdmin() {
  const servers = useApi<{ servers: ServerDTO[] }>("/api/servers", 6000);
  return (
    <>
      <PageHeader
        title="Server"
        subtitle="Semua server di platform."
        actions={
          <Link href="/admin/servers/new" className="inline-flex h-10 items-center gap-2 rounded-xl bg-neon-cyan px-4 text-sm font-semibold text-[#041014] transition-colors hover:bg-[#5ff7ff]">
            <Plus className="h-4 w-4" />Server baru
          </Link>
        }
      />
      {servers.loading ? (
        <Skeleton className="h-48" />
      ) : !servers.data?.servers.length ? (
        <EmptyState icon={<ServerIcon className="mx-auto h-10 w-10" />} title="Belum ada server" hint="Pastikan sudah ada node online dan port yang dialokasikan." action={<Link href="/admin/servers/new" className="text-sm font-medium text-neon-cyan hover:underline">Buat server pertama</Link>} />
      ) : (
        <Card className="overflow-x-auto">
          <table className="w-full min-w-[720px] text-sm">
            <thead className="text-left text-xs uppercase tracking-wide text-muted">
              <tr><th className="p-3">Nama</th><th className="p-3">Egg</th><th className="p-3">Node</th><th className="p-3">Resource</th><th className="p-3">Status</th><th className="p-3">Daya</th></tr>
            </thead>
            <tbody>
              {servers.data.servers.map((s) => (
                <tr key={s.id} className="border-t border-fg/5 hover:bg-fg/[0.03]">
                  <td className="p-3">
                    <Link href={`/servers/${s.id}`} className="font-medium hover:text-neon-cyan">{s.name}</Link>
                    <div className="font-mono text-[11px] text-muted">{s.address ? `${s.address.host}:${s.address.port}` : s.shortId}</div>
                  </td>
                  <td className="p-3 text-muted">{s.egg.name}</td>
                  <td className="p-3 text-muted">{s.node.name}{!s.node.online && <span className="text-amber-400"> (off)</span>}</td>
                  <td className="p-3 font-mono text-xs text-muted">{formatLimitMb(s.limits.memoryMb)} · {s.limits.cpuPercent > 0 ? `${s.limits.cpuPercent}%` : "Tanpa batas"} · {formatLimitMb(s.limits.diskMb)}</td>
                  <td className="p-3"><StatusBadge status={s.status} /></td>
                  <td className="p-3"><div className="flex flex-wrap items-center gap-2"><PowerButtons serverId={s.id} status={s.status} suspended={s.suspended} compact onDone={() => setTimeout(() => void servers.reload(), 1200)} /><SuspendButton serverId={s.id} suspended={s.suspended} compact onDone={() => setTimeout(() => void servers.reload(), 600)} /></div></td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}
    </>
  );
}
