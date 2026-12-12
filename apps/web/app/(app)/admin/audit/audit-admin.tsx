"use client";
import { ChevronLeft, ChevronRight, Search } from "lucide-react";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { Button } from "@/components/ui/button";
import { Card, Skeleton } from "@/components/ui/card";
import { Input } from "@/components/ui/form";
import { Pill } from "@/components/ui/status-badge";
import { useApi } from "@/lib/client";

interface Log { id: string; actorLabel: string; action: string; targetType: string | null; targetId: string | null; metadata: Record<string, unknown> | null; ip: string | null; createdAt: string }

export function AuditAdmin() {
  const [q, setQ] = React.useState("");
  const [dq, setDq] = React.useState("");
  const [page, setPage] = React.useState(1);
  React.useEffect(() => { const t = setTimeout(() => { setDq(q); setPage(1); }, 350); return () => clearTimeout(t); }, [q]);
  const { data, loading } = useApi<{ total: number; logs: Log[] }>(`/api/admin/audit?page=${page}&q=${encodeURIComponent(dq)}`, 10000);
  const pages = Math.max(1, Math.ceil((data?.total ?? 0) / 50));
  const tone = (a: string) => (a.includes("failed") || a.includes("delete") ? "bad" : a.startsWith("auth") ? "info" : a.includes("power") ? "warn" : "muted");
  return (
    <>
      <PageHeader title="Log audit" subtitle="Catatan semua aksi penting. Rahasia dan token tidak pernah disimpan." />
      <div className="relative mb-4 max-w-sm"><Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted" /><Input className="pl-9" placeholder="Filter aksi, mis. server.power" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Filter aksi" /></div>
      {loading ? <Skeleton className="h-64" /> : (
        <Card className="overflow-x-auto">
          <table className="w-full min-w-[760px] text-sm">
            <thead className="text-left text-xs uppercase tracking-wide text-muted"><tr><th className="p-3">Waktu</th><th className="p-3">Aktor</th><th className="p-3">Aksi</th><th className="p-3">Target</th><th className="p-3">IP</th><th className="p-3">Detail</th></tr></thead>
            <tbody>{data?.logs.map((l) => (
              <tr key={l.id} className="border-t border-fg/5 align-top hover:bg-fg/5">
                <td className="whitespace-nowrap p-3 text-xs text-muted">{new Date(l.createdAt).toLocaleString("id-ID")}</td>
                <td className="p-3">{l.actorLabel}</td>
                <td className="p-3"><Pill tone={tone(l.action)}>{l.action}</Pill></td>
                <td className="p-3 font-mono text-xs text-muted">{l.targetType ? `${l.targetType}:${(l.targetId ?? "").slice(0, 8)}` : "—"}</td>
                <td className="p-3 font-mono text-xs text-muted">{l.ip ?? "—"}</td>
                <td className="max-w-xs truncate p-3 font-mono text-[11px] text-muted" title={l.metadata ? JSON.stringify(l.metadata) : ""}>{l.metadata ? JSON.stringify(l.metadata) : ""}</td>
              </tr>))}
              {data?.logs.length === 0 && <tr><td colSpan={6} className="p-10 text-center text-muted">Tidak ada catatan</td></tr>}</tbody>
          </table>
        </Card>
      )}
      <div className="mt-4 flex items-center justify-between text-sm text-muted"><span>{data?.total ?? 0} catatan</span><div className="flex items-center gap-2"><Button size="sm" disabled={page <= 1} onClick={() => setPage(page - 1)} aria-label="Sebelumnya"><ChevronLeft className="h-4 w-4" /></Button><span>{page} / {pages}</span><Button size="sm" disabled={page >= pages} onClick={() => setPage(page + 1)} aria-label="Berikutnya"><ChevronRight className="h-4 w-4" /></Button></div></div>
    </>
  );
}
