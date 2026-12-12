"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Input, Select } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface Egg {
  id: string;
  name: string;
  nest: { name: string } | null;
  variables: { envKey: string; name: string; defaultValue: string; description: string | null; rules: { type?: string; options?: string[] } }[];
}

export function ServerCreate() {
  const toast = useToast();
  const router = useRouter();
  const users = useApi<{ users: { id: string; username: string }[] }>("/api/admin/users");
  const nodes = useApi<{ nodes: { id: string; name: string; online: boolean }[] }>("/api/admin/nodes");
  const eggs = useApi<{ eggs: Egg[] }>("/api/admin/eggs");
  const [busy, setBusy] = React.useState(false);
  const [f, setF] = React.useState({ name: "", ownerId: "", nodeId: "", eggId: "", allocationId: "", memoryMb: 1024, swapMb: 0, cpuPercent: 100, diskMb: 5120 });
  const [vars, setVars] = React.useState<Record<string, string>>({});
  const allocs = useApi<{ allocations: { id: string; ip: string; port: number; alias: string | null }[] }>(f.nodeId ? `/api/admin/nodes/${f.nodeId}/allocations?free=1` : null);
  const egg = eggs.data?.eggs.find((e) => e.id === f.eggId);

  // Isi variabel dengan default egg setiap kali egg berganti.
  React.useEffect(() => {
    if (egg) setVars(Object.fromEntries(egg.variables.map((v) => [v.envKey, v.defaultValue])));
  }, [egg?.id]); // eslint-disable-line react-hooks/exhaustive-deps

  const set = (k: keyof typeof f, v: string | number) => setF((x) => ({ ...x, [k]: v }));

  const create = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      const r = await api<{ server: { id: string } }>("/api/servers", { method: "POST", body: { ...f, variables: vars } });
      toast.success("Server dibuat. Instalasi berjalan di node…");
      router.push(`/servers/${r.server.id}`);
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal membuat server");
      setBusy(false);
    }
  };

  return (
    <FormPage
      title="Server baru"
      subtitle="Buat server untuk pelanggan. Pilih egg untuk menentukan template, lalu node dan port utama."
      back={{ href: "/admin/servers", label: "Kembali ke daftar server" }}
      aside={
        <Card className="space-y-2 p-5 text-sm text-muted">
          <div className="font-display font-semibold text-fg">Catatan</div>
          <p>Port utama harus dari node yang dipilih. Tambahkan port di halaman Node → Port bila daftar kosong.</p>
          <p>RAM dan disk adalah batas untuk server ini. Disk bersifat batas lunak yang dipantau berkala.</p>
        </Card>
      }
    >
      <form onSubmit={create} className="space-y-8">
        <Section title="Identitas">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Nama server" className="sm:col-span-2"><Input required autoFocus value={f.name} onChange={(e) => set("name", e.target.value)} placeholder="Survival Budi" /></Field>
            <Field label="Pemilik">
              <Select required value={f.ownerId} onChange={(e) => set("ownerId", e.target.value)}>
                <option value="">— pilih pemilik —</option>
                {users.data?.users.map((u) => <option key={u.id} value={u.id}>{u.username}</option>)}
              </Select>
            </Field>
            <Field label="Egg (template)" hint={egg ? `${egg.nest?.name ?? "Tanpa nest"} — ${egg.name}` : "Nest — Egg"}>
              <Select required value={f.eggId} onChange={(e) => set("eggId", e.target.value)}>
                <option value="">— pilih egg —</option>
                {eggs.data?.eggs.map((x) => <option key={x.id} value={x.id}>{x.nest?.name ?? "Tanpa nest"} — {x.name}</option>)}
              </Select>
            </Field>
          </div>
        </Section>

        <Section title="Lokasi & jaringan">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Node">
              <Select required value={f.nodeId} onChange={(e) => { set("nodeId", e.target.value); set("allocationId", ""); }}>
                <option value="">— pilih node —</option>
                {nodes.data?.nodes.map((n) => <option key={n.id} value={n.id}>{n.name}{n.online ? "" : " (offline)"}</option>)}
              </Select>
            </Field>
            <Field label="Port utama" hint={f.nodeId && allocs.data?.allocations.length === 0 ? "Node belum punya port bebas" : undefined}>
              <Select required value={f.allocationId} onChange={(e) => set("allocationId", e.target.value)}>
                <option value="">— pilih port —</option>
                {allocs.data?.allocations.map((a) => <option key={a.id} value={a.id}>{a.alias ?? a.ip}:{a.port}</option>)}
              </Select>
            </Field>
          </div>
        </Section>

        <Section title="Batas resource">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
            <Field label="RAM (MB)" hint="0 = tanpa batas"><Input type="number" min={0} required value={f.memoryMb} onChange={(e) => set("memoryMb", Number(e.target.value))} /></Field>
            <Field label="CPU (%)" hint="100 = 1 core · 0 = tanpa batas"><Input type="number" min={0} required value={f.cpuPercent} onChange={(e) => set("cpuPercent", Number(e.target.value))} /></Field>
            <Field label="Disk (MB)" hint="Batas lunak · 0 = tanpa batas"><Input type="number" min={0} required value={f.diskMb} onChange={(e) => set("diskMb", Number(e.target.value))} /></Field>
            <Field label="Swap (MB)"><Input type="number" min={0} value={f.swapMb} onChange={(e) => set("swapMb", Number(e.target.value))} /></Field>
          </div>
        </Section>

        {egg && egg.variables.length > 0 && (
          <Section title="Variabel egg" hint={`Pengaturan khusus dari egg ${egg.name}.`}>
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              {egg.variables.map((v) => (
                <Field key={v.envKey} label={v.name} hint={v.description ?? v.envKey}>
                  {v.rules.type === "enum" ? (
                    <Select value={vars[v.envKey] ?? ""} onChange={(e) => setVars({ ...vars, [v.envKey]: e.target.value })}>
                      {(v.rules.options ?? []).map((o) => <option key={o}>{o}</option>)}
                    </Select>
                  ) : (
                    <Input value={vars[v.envKey] ?? ""} onChange={(e) => setVars({ ...vars, [v.envKey]: e.target.value })} />
                  )}
                </Field>
              ))}
            </div>
          </Section>
        )}

        <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
          <Button variant="ghost" onClick={() => router.push("/admin/servers")}>Batal</Button>
          <Button type="submit" variant="primary" loading={busy}>Buat server</Button>
        </div>
      </form>
    </FormPage>
  );
}
