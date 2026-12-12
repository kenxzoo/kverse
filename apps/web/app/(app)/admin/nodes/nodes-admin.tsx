"use client";
import { motion } from "framer-motion";
import { Network, Pencil, Plus, Terminal, Trash2 } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { Button } from "@/components/ui/button";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { Confirm } from "@/components/ui/modal";
import { Pill } from "@/components/ui/status-badge";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";
import { formatMb } from "@/lib/utils";

interface NodeRow {
  id: string;
  extId: number;
  name: string;
  description: string | null;
  location: string;
  locationId: string;
  memoryMb: number;
  memoryOverallocate: number;
  diskMb: number;
  diskOverallocate: number;
  uploadLimitMb: number;
  usedMemoryMb: number;
  usedDiskMb: number;
  servers: number;
  allocations: number;
  daemonVersion: string | null;
  online: boolean;
}

function Meter({ used, total, label }: { used: number; total: number; label: string }) {
  const pct = total ? Math.min(100, (used / total) * 100) : 0;
  return (
    <div>
      <div className="mb-1.5 flex justify-between text-xs text-muted">
        <span>{label}</span>
        <span className="font-mono">{formatMb(used)} / {formatMb(total)}</span>
      </div>
      <div className="h-1.5 overflow-hidden rounded-full bg-fg/10">
        <motion.div className="h-full rounded-full bg-neon-cyan" initial={{ width: 0 }} animate={{ width: `${pct}%` }} transition={{ duration: 0.4 }} />
      </div>
    </div>
  );
}

export function NodesAdmin() {
  const toast = useToast();
  const nodes = useApi<{ nodes: NodeRow[] }>("/api/admin/nodes", 8000);
  const [del, setDel] = React.useState<NodeRow | null>(null);

  return (
    <>
      <PageHeader
        title="Node"
        subtitle="VPS fisik tempat container server berjalan. Daemon node terhubung keluar ke panel."
        actions={
          <Link href="/admin/nodes/new" className="inline-flex h-10 items-center gap-2 rounded-xl bg-neon-cyan px-4 text-sm font-semibold text-[#041014] transition-colors hover:bg-[#5ff7ff]">
            <Plus className="h-4 w-4" />Node baru
          </Link>
        }
      />
      {nodes.loading ? (
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-2"><Skeleton className="h-52" /><Skeleton className="h-52" /></div>
      ) : nodes.data?.nodes.length === 0 ? (
        <EmptyState icon={<Network className="mx-auto h-10 w-10" />} title="Belum ada node" hint="Buat lokasi terlebih dulu, lalu tambahkan node dan jalankan perintah pemasangan di VPS node." action={<Link href="/admin/nodes/new" className="text-sm font-medium text-neon-cyan hover:underline">Buat node pertama</Link>} />
      ) : (
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
          {nodes.data?.nodes.map((n) => (
            <Card key={n.id} className="space-y-5 p-5">
              <div className="flex items-start justify-between gap-3">
                <div className="min-w-0">
                  <div className="truncate font-display text-lg font-semibold">{n.name}</div>
                  <div className="font-mono text-xs text-neon-cyan">ID {n.extId}</div>
                  <div className="text-xs text-muted">{n.location} · {n.servers} server · {n.allocations} port{n.daemonVersion ? ` · daemon v${n.daemonVersion}` : ""}</div>
                </div>
                <Pill tone={n.online ? "ok" : "bad"}><span className={`h-1.5 w-1.5 rounded-full bg-current ${n.online ? "animate-pulse" : ""}`} />{n.online ? "Online" : "Offline"}</Pill>
              </div>
              <Meter used={n.usedMemoryMb} total={Math.floor(n.memoryMb * (100 + n.memoryOverallocate) / 100)} label="RAM dialokasikan" />
              <Meter used={n.usedDiskMb} total={Math.floor(n.diskMb * (100 + n.diskOverallocate) / 100)} label="Disk dialokasikan" />
              <div className="flex flex-wrap gap-2 border-t border-fg/10 pt-4">
                <Link href={`/admin/nodes/${n.id}/ports`} className="inline-flex h-8 items-center gap-1.5 rounded-xl border border-fg/15 px-3 text-xs font-medium hover:border-neon-cyan/50"><Network className="h-3.5 w-3.5" />Port</Link>
                <Link href={`/admin/nodes/${n.id}/install`} className="inline-flex h-8 items-center gap-1.5 rounded-xl border border-fg/15 px-3 text-xs font-medium hover:border-neon-cyan/50"><Terminal className="h-3.5 w-3.5" />Perintah pasang</Link>
                <Link href={`/admin/nodes/${n.id}/edit`} className="inline-flex h-8 items-center gap-1.5 rounded-xl border border-fg/15 px-3 text-xs font-medium hover:border-neon-cyan/50"><Pencil className="h-3.5 w-3.5" />Edit</Link>
                <button onClick={() => setDel(n)} aria-label={`Hapus ${n.name}`} className="ml-auto inline-flex h-8 w-8 items-center justify-center rounded-xl text-red-400 hover:bg-red-500/10"><Trash2 className="h-3.5 w-3.5" /></button>
              </div>
            </Card>
          ))}
        </div>
      )}

      <Confirm
        open={!!del}
        danger
        title="Hapus node?"
        message={<>Node <b>{del?.name}</b> dan alokasi portnya akan dihapus. Node harus tidak memiliki server.</>}
        confirmLabel="Hapus"
        onClose={() => setDel(null)}
        onConfirm={async () => {
          try {
            await api(`/api/admin/nodes/${del!.id}`, { method: "DELETE" });
            toast.success("Node dihapus");
            void nodes.reload();
          } catch (e) {
            toast.error(e instanceof Error ? e.message : "Gagal");
            throw e;
          }
        }}
      />
    </>
  );
}
