"use client";
import { Save, Trash2 } from "lucide-react";
import { useRouter } from "next/navigation";
import * as React from "react";
import { useUser } from "@/components/user-context";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Input, Select } from "@/components/ui/form";
import { Confirm } from "@/components/ui/modal";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";
import type { ServerDTO } from "@/lib/types";
import { formatMb, formatLimitMb } from "@/lib/utils";

export function SettingsTab({ server, onSaved }: { server: ServerDTO; onSaved: () => void }) {
  const user = useUser();
  const toast = useToast();
  const router = useRouter();
  const admin = user.role === "ADMIN";
  const [name, setName] = React.useState(server.name);
  const [vars, setVars] = React.useState<Record<string, string>>(Object.fromEntries(server.variables.map((v) => [v.envKey, v.value])));
  const [limits, setLimits] = React.useState(server.limits);
  const [busy, setBusy] = React.useState(false);
  const [delOpen, setDelOpen] = React.useState(false);

  const save = async () => {
    setBusy(true);
    try {
      const changed = Object.fromEntries(server.variables.filter((v) => v.editable && vars[v.envKey] !== v.value).map((v) => [v.envKey, vars[v.envKey]]));
      const r = await api<{ synced: boolean }>(`/api/servers/${server.id}`, {
        method: "PATCH",
        body: { name, ...(Object.keys(changed).length ? { variables: changed } : {}), ...(admin ? { limits } : {}) },
      });
      toast.success(r.synced ? "Tersimpan. Perubahan berlaku saat server dijalankan ulang." : "Tersimpan (node offline: akan disinkronkan saat server dijalankan).");
      onSaved();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal menyimpan");
    } finally {
      setBusy(false);
    }
  };

  const info: [string, string][] = [
    ["ID server", server.shortId],
    ["Template (egg)", server.egg.name],
    ["Node", `${server.node.name} (${server.node.location})`],
    ["Alamat", server.address ? `${server.address.host}:${server.address.port}` : "—"],
    ["RAM", formatLimitMb(server.limits.memoryMb)],
    ["CPU", server.limits.cpuPercent > 0 ? `${server.limits.cpuPercent}%` : "Tanpa batas"],
    ["Disk (batas lunak)", formatLimitMb(server.limits.diskMb)],
  ];

  return (
    <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
      <Card className="space-y-4 p-5">
        <h2 className="font-display text-lg font-semibold">Informasi</h2>
        <dl className="grid grid-cols-2 gap-x-4 gap-y-3 text-sm">
          {info.map(([k, v]) => (<React.Fragment key={k}><dt className="text-muted">{k}</dt><dd className="break-all font-mono text-xs">{v}</dd></React.Fragment>))}
        </dl>
      </Card>

      <Card className="space-y-4 p-5">
        <h2 className="font-display text-lg font-semibold">Pengaturan</h2>
        <Field label="Nama server"><Input value={name} onChange={(e) => setName(e.target.value)} maxLength={80} /></Field>
        {server.variables.map((v) => {
          const rules = v.rules ?? {};
          return (
            <Field key={v.id} label={v.name} hint={v.description ?? (v.editable ? undefined : "Hanya admin yang bisa mengubah")}>
              {rules.type === "enum" ? (
                <Select value={vars[v.envKey]} disabled={!v.editable} onChange={(e) => setVars({ ...vars, [v.envKey]: e.target.value })}>{(rules.options ?? []).map((o: string) => <option key={o}>{o}</option>)}</Select>
              ) : (
                <Input value={vars[v.envKey]} disabled={!v.editable} onChange={(e) => setVars({ ...vars, [v.envKey]: e.target.value })} />
              )}
            </Field>
          );
        })}
        {admin && (
          <div className="grid grid-cols-2 gap-3 rounded-xl border border-neon-violet/25 p-3">
            <div className="col-span-2 text-xs font-medium uppercase tracking-wide text-neon-violet">Batas resource (admin)</div>
            <Field label="RAM (MB)" hint="0 = tanpa batas"><Input type="number" min={0} value={limits.memoryMb} onChange={(e) => setLimits({ ...limits, memoryMb: Number(e.target.value) })} /></Field>
            <Field label="Swap (MB)" hint="-1 = tanpa batas · 0 = tanpa swap"><Input type="number" min={-1} value={limits.swapMb} onChange={(e) => setLimits({ ...limits, swapMb: Number(e.target.value) })} /></Field>
            <Field label="CPU (%)" hint="100 = 1 core · 0 = tanpa batas"><Input type="number" min={0} value={limits.cpuPercent} onChange={(e) => setLimits({ ...limits, cpuPercent: Number(e.target.value) })} /></Field>
            <Field label="Disk (MB)" hint="0 = tanpa batas"><Input type="number" min={0} value={limits.diskMb} onChange={(e) => setLimits({ ...limits, diskMb: Number(e.target.value) })} /></Field>
          </div>
        )}
        <Button variant="primary" loading={busy} onClick={() => void save()}><Save className="h-4 w-4" />Simpan perubahan</Button>
      </Card>

      {admin && (
        <Card className="space-y-3 border-red-500/30 p-5 lg:col-span-2">
          <h2 className="font-display text-lg font-semibold text-red-400">Zona berbahaya</h2>
          <p className="text-sm text-muted">Menghapus server akan menghentikan container dan menghapus seluruh file server di node.</p>
          <Button variant="danger" onClick={() => setDelOpen(true)}><Trash2 className="h-4 w-4" />Hapus server</Button>
        </Card>
      )}
      <Confirm open={delOpen} danger title="Hapus server ini?" message={<>Semua data <b>{server.name}</b> akan hilang permanen.</>} confirmLabel="Hapus permanen" onClose={() => setDelOpen(false)}
        onConfirm={async () => {
          try { await api(`/api/servers/${server.id}`, { method: "DELETE" }); toast.success("Server dihapus"); router.push("/dashboard"); }
          catch (e) { toast.error(e instanceof Error ? e.message : "Gagal menghapus"); throw e; }
        }} />
    </div>
  );
}
