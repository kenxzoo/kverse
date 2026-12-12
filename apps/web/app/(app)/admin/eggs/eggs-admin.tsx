"use client";
import { Download, Egg as EggIcon, FileUp, FolderPlus, Pencil, Plus, Trash2 } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { Button } from "@/components/ui/button";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { Confirm } from "@/components/ui/modal";
import { Pill } from "@/components/ui/status-badge";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface EggRow {
  id: string;
  extId: number;
  name: string;
  description: string | null;
  author: string | null;
  dockerImage: string;
  startup: string;
  stopType: string;
  stopValue: string;
  nest: { id: string; extId: number; name: string } | null;
  variables: unknown[];
  _count: { servers: number };
}

const linkBtn = "inline-flex h-8 items-center gap-1.5 rounded-xl border border-fg/15 px-3 text-xs font-medium transition-colors hover:border-neon-cyan/50";

export function EggsAdmin() {
  const toast = useToast();
  const eggs = useApi<{ eggs: EggRow[] }>("/api/admin/eggs");
  const [del, setDel] = React.useState<EggRow | null>(null);

  // Kelompokkan per nest: "Nest — Egg" sesuai cara Pterodactyl menampilkan egg.
  const groups = React.useMemo(() => {
    const m = new Map<string, { title: string; items: EggRow[] }>();
    for (const e of eggs.data?.eggs ?? []) {
      const key = e.nest?.id ?? "none";
      const g = m.get(key) ?? { title: e.nest?.name ?? "Tanpa nest", items: [] };
      g.items.push(e);
      m.set(key, g);
    }
    return [...m.values()].sort((a, b) => a.title.localeCompare(b.title));
  }, [eggs.data]);

  const exportEgg = async (e: EggRow) => {
    try {
      const data = await api<Record<string, unknown>>(`/api/admin/eggs/${e.id}/export`);
      const blob = new Blob([JSON.stringify(data, null, 2)], { type: "application/json" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `${e.name.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "egg"}.json`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 1000);
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal mengekspor");
    }
  };

  return (
    <>
      <PageHeader
        title="Egg"
        subtitle="Template server, dikelompokkan per nest. Format impor dan ekspor sama dengan Pterodactyl (PTDL_v2)."
        actions={
          <>
            <Link href="/admin/eggs/nests/new" className={linkBtn + " h-10 px-4 text-sm"}><FolderPlus className="h-4 w-4" />Nest baru</Link>
            <Link href="/admin/eggs/import" className={linkBtn + " h-10 px-4 text-sm"}><FileUp className="h-4 w-4" />Impor JSON</Link>
            <Link href="/admin/eggs/new" className="inline-flex h-10 items-center gap-2 rounded-xl bg-neon-cyan px-4 text-sm font-semibold text-[#041014] hover:bg-[#5ff7ff]"><Plus className="h-4 w-4" />Egg baru</Link>
          </>
        }
      />
      {eggs.loading ? (
        <Skeleton className="h-40" />
      ) : !eggs.data?.eggs.length ? (
        <EmptyState icon={<EggIcon className="mx-auto h-10 w-10" />} title="Belum ada egg" hint="Egg bawaan (Node.js & Minecraft) dibuat otomatis oleh installer. Kamu juga bisa mengimpor JSON egg Pterodactyl." />
      ) : (
        <div className="space-y-8">
          {groups.map((g) => (
            <section key={g.title} className="space-y-3">
              <div className="flex items-center gap-2">
                <h2 className="font-display text-base font-semibold">{g.title}</h2>
                <span className="text-xs text-muted">{g.items.length} egg</span>
                <span className="font-mono text-xs text-muted">ID nest {g.items[0]?.nest?.extId ?? "-"}</span>
              </div>
              <div className="grid grid-cols-1 gap-4 md:grid-cols-2 xl:grid-cols-3">
                {g.items.map((e) => (
                  <Card key={e.id} className="flex flex-col gap-3 p-5">
                    <div className="flex items-start justify-between gap-2">
                      <div className="min-w-0">
                        <div className="truncate font-display font-semibold">{g.title} — {e.name}</div>
                        <div className="truncate text-xs text-muted">{e.description ?? "Tanpa deskripsi"}{e.author ? ` · oleh ${e.author}` : ""}</div>
                      </div>
                      <Pill tone="info">{e._count.servers} server</Pill>
                    </div>
                    <div className="space-y-1 font-mono text-[11px] text-muted">
                      <div className="font-mono text-xs text-neon-cyan">ID egg {e.extId}</div>
                      <div className="truncate">image: {e.dockerImage}</div>
                      <div className="truncate">stop: {e.stopType === "SIGNAL" ? `sinyal ${e.stopValue}` : e.stopValue} · {e.variables.length} variabel</div>
                    </div>
                    <div className="mt-auto flex flex-wrap gap-2 border-t border-fg/10 pt-3">
                      <Link href={`/admin/eggs/${e.id}/edit`} className={linkBtn}><Pencil className="h-3.5 w-3.5" />Edit</Link>
                      <button onClick={() => void exportEgg(e)} className={linkBtn}><Download className="h-3.5 w-3.5" />Ekspor JSON</button>
                      <button onClick={() => setDel(e)} aria-label={`Hapus ${e.name}`} className="ml-auto inline-flex h-8 w-8 items-center justify-center rounded-xl text-red-400 hover:bg-red-500/10"><Trash2 className="h-3.5 w-3.5" /></button>
                    </div>
                  </Card>
                ))}
              </div>
            </section>
          ))}
        </div>
      )}

      <Confirm
        open={!!del}
        danger
        title="Hapus egg?"
        message={<>Egg <b>{del?.name}</b> akan dihapus (harus tanpa server).</>}
        confirmLabel="Hapus"
        onClose={() => setDel(null)}
        onConfirm={async () => {
          try {
            await api(`/api/admin/eggs/${del!.id}`, { method: "DELETE" });
            void eggs.reload();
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
