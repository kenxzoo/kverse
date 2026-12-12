"use client";
import { Plus, Trash2 } from "lucide-react";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Input } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface Alloc { id: string; ip: string; port: number; alias: string | null; server: { id: string; name: string } | null }

/** Halaman port node: tambah rentang port dan hapus port yang belum dipakai. */
export function PortsView({ id }: { id: string }) {
  const toast = useToast();
  const nodes = useApi<{ nodes: { id: string; name: string }[] }>("/api/admin/nodes");
  const list = useApi<{ allocations: Alloc[] }>(`/api/admin/nodes/${id}/allocations`);
  const name = nodes.data?.nodes.find((n) => n.id === id)?.name ?? "";
  const [f, setF] = React.useState({ ip: "0.0.0.0", portStart: 25565, portEnd: 25574, alias: "" });
  const [busy, setBusy] = React.useState(false);

  const add = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      const r = await api<{ created: number }>(`/api/admin/nodes/${id}/allocations`, { method: "POST", body: { ...f, alias: f.alias || null } });
      toast.success(`${r.created} port ditambahkan`);
      void list.reload();
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
    } finally {
      setBusy(false);
    }
  };

  const remove = async (a: Alloc) => {
    try {
      await api(`/api/admin/allocations/${a.id}`, { method: "DELETE" });
      void list.reload();
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
    }
  };

  return (
    <FormPage title={`Port node ${name}`} subtitle="Port yang tersedia untuk server pelanggan. Port yang sudah dipakai server tidak bisa dihapus." back={{ href: "/admin/nodes", label: "Kembali ke daftar node" }}>
      <div className="space-y-8">
        <form onSubmit={add}>
          <Section title="Tambah rentang port">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
              <Field label="IP bind"><Input value={f.ip} onChange={(e) => setF({ ...f, ip: e.target.value })} /></Field>
              <Field label="Port awal"><Input type="number" value={f.portStart} onChange={(e) => setF({ ...f, portStart: Number(e.target.value) })} /></Field>
              <Field label="Port akhir"><Input type="number" value={f.portEnd} onChange={(e) => setF({ ...f, portEnd: Number(e.target.value) })} /></Field>
              <Field label="Alias publik" hint="IP/domain untuk pelanggan"><Input value={f.alias} onChange={(e) => setF({ ...f, alias: e.target.value })} placeholder="play.contoh.com" /></Field>
            </div>
            <div className="pt-2"><Button type="submit" variant="primary" loading={busy}><Plus className="h-4 w-4" />Tambah rentang</Button></div>
          </Section>
        </form>

        <Section title={`Daftar port (${list.data?.allocations.length ?? 0})`}>
          <Card className="overflow-x-auto">
            <table className="w-full min-w-[520px] text-sm">
              <thead className="text-left text-xs uppercase tracking-wide text-muted">
                <tr><th className="p-3">IP</th><th className="p-3">Port</th><th className="p-3">Alias</th><th className="p-3">Status</th><th className="p-3" /></tr>
              </thead>
              <tbody>
                {list.data?.allocations.map((a) => (
                  <tr key={a.id} className="border-t border-fg/5">
                    <td className="p-3 font-mono text-xs">{a.ip}</td>
                    <td className="p-3 font-mono text-xs">{a.port}</td>
                    <td className="p-3 text-xs text-muted">{a.alias ?? "—"}</td>
                    <td className="p-3 text-xs">{a.server ? <span>dipakai · {a.server.name}</span> : <span className="text-emerald-400">bebas</span>}</td>
                    <td className="p-3 text-right">
                      {!a.server && (
                        <button onClick={() => void remove(a)} aria-label={`Hapus port ${a.port}`} className="inline-flex h-8 w-8 items-center justify-center rounded-lg text-red-400 hover:bg-red-500/10"><Trash2 className="h-3.5 w-3.5" /></button>
                      )}
                    </td>
                  </tr>
                ))}
                {list.data?.allocations.length === 0 && <tr><td colSpan={5} className="p-6 text-center text-muted">Belum ada port. Tambahkan rentang di atas.</td></tr>}
              </tbody>
            </table>
          </Card>
        </Section>
      </div>
    </FormPage>
  );
}
