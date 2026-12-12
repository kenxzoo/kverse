"use client";
import { MapPin, Plus, Trash2 } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { Confirm } from "@/components/ui/modal";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface Loc { id: string; extId: number; short: string; description: string | null; _count: { nodes: number } }

export function LocationsAdmin() {
  const toast = useToast();
  const { data, loading, reload } = useApi<{ locations: Loc[] }>("/api/admin/locations");
  const [del, setDel] = React.useState<Loc | null>(null);
  return (
    <>
      <PageHeader
        title="Lokasi"
        subtitle="Pengelompokan node berdasarkan wilayah atau datacenter."
        actions={
          <Link href="/admin/locations/new" className="inline-flex h-10 items-center gap-2 rounded-xl bg-neon-cyan px-4 text-sm font-semibold text-[#041014] transition-colors hover:bg-[#5ff7ff]">
            <Plus className="h-4 w-4" />Lokasi baru
          </Link>
        }
      />
      {loading ? (
        <Skeleton className="h-40" />
      ) : data?.locations.length === 0 ? (
        <EmptyState icon={<MapPin className="mx-auto h-10 w-10" />} title="Belum ada lokasi" hint="Contoh: id-jkt untuk Jakarta." action={<Link href="/admin/locations/new" className="text-sm font-medium text-neon-cyan hover:underline">Buat lokasi pertama</Link>} />
      ) : (
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
          {data?.locations.map((l) => (
            <Card key={l.id} className="flex items-center justify-between gap-3 p-4">
              <div className="min-w-0">
                <div className="flex items-center gap-2 font-mono font-semibold"><MapPin className="h-4 w-4 text-neon-cyan" /><span className="truncate">{l.short}</span></div>
                <div className="font-mono text-xs text-neon-cyan">ID {l.extId}</div>
                <div className="truncate text-xs text-muted">{l.description ?? "—"} · {l._count.nodes} node</div>
              </div>
              <button onClick={() => setDel(l)} aria-label={`Hapus ${l.short}`} className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-xl text-red-400 hover:bg-red-500/10"><Trash2 className="h-4 w-4" /></button>
            </Card>
          ))}
        </div>
      )}
      <Confirm
        open={!!del}
        danger
        title="Hapus lokasi?"
        message={<>Lokasi <b>{del?.short}</b> akan dihapus (harus tanpa node).</>}
        confirmLabel="Hapus"
        onClose={() => setDel(null)}
        onConfirm={async () => {
          try {
            await api(`/api/admin/locations/${del!.id}`, { method: "DELETE" });
            void reload();
            toast.success("Dihapus");
          } catch (e) {
            toast.error(e instanceof Error ? e.message : "Gagal");
            throw e;
          }
        }}
      />
    </>
  );
}
