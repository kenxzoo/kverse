"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { NodeInstallPanel } from "@/components/node-install-panel";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Input, Select } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface NodeRow {
  id: string;
  name: string;
  description: string | null;
  locationId: string;
  memoryMb: number;
  memoryOverallocate: number;
  diskMb: number;
  diskOverallocate: number;
  uploadLimitMb: number;
}

const EMPTY = { name: "", description: "", locationId: "", memoryMb: 4096, memoryOverallocate: 0, diskMb: 40960, diskOverallocate: 0, uploadLimitMb: 95 };
type FormValues = typeof EMPTY;

/** Form node: dipakai untuk halaman "Node baru" dan "Edit node". */
export function NodeForm({ mode, id }: { mode: "create" | "edit"; id?: string }) {
  const toast = useToast();
  const router = useRouter();
  const locs = useApi<{ locations: { id: string; short: string }[] }>("/api/admin/locations");
  const nodes = useApi<{ nodes: NodeRow[] }>(mode === "edit" ? "/api/admin/nodes" : null);
  const [v, setV] = React.useState<FormValues>(EMPTY);
  const [ready, setReady] = React.useState(mode === "create");
  const [busy, setBusy] = React.useState(false);
  const [created, setCreated] = React.useState<null | { name: string; token: string; command: string; mins: number }>(null);

  // Mode edit: isi form sekali saat data node tiba (tidak menimpa ketikan pengguna).
  React.useEffect(() => {
    if (mode !== "edit" || ready || !nodes.data) return;
    const n = nodes.data.nodes.find((x) => x.id === id);
    if (!n) return;
    setV({ name: n.name, description: n.description ?? "", locationId: n.locationId, memoryMb: n.memoryMb, memoryOverallocate: n.memoryOverallocate, diskMb: n.diskMb, diskOverallocate: n.diskOverallocate, uploadLimitMb: n.uploadLimitMb });
    setReady(true);
  }, [mode, id, nodes.data, ready]);

  // Mode buat: pilih lokasi pertama secara otomatis bila belum dipilih.
  React.useEffect(() => {
    if (mode !== "create" || v.locationId || !locs.data?.locations[0]) return;
    setV((x) => ({ ...x, locationId: locs.data!.locations[0].id }));
  }, [mode, v.locationId, locs.data]);

  const set = <K extends keyof FormValues>(k: K, val: FormValues[K]) => setV((x) => ({ ...x, [k]: val }));

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      const body = { ...v, description: v.description || null };
      if (mode === "edit") {
        await api(`/api/admin/nodes/${id}`, { method: "PATCH", body });
        toast.success("Node diperbarui");
        router.push("/admin/nodes");
        return;
      }
      const r = await api<{ node: { name: string }; token: string; installCommand: string; expiresInSec: number }>("/api/admin/nodes", { method: "POST", body });
      toast.success("Node dibuat. Jalankan perintah pemasangan di VPS node.");
      setCreated({ name: r.node.name, token: r.token, command: r.installCommand, mins: Math.round(r.expiresInSec / 60) });
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal menyimpan node");
    } finally {
      setBusy(false);
    }
  };

  if (created) {
    return (
      <FormPage title="Node dibuat" back={{ href: "/admin/nodes", label: "Kembali ke daftar node" }}>
        <NodeInstallPanel {...created} />
        <div className="mt-6 flex flex-wrap gap-2">
          <Button variant="primary" onClick={() => router.push("/admin/nodes")}>Selesai</Button>
        </div>
      </FormPage>
    );
  }

  const loading = mode === "edit" && !ready;
  return (
    <FormPage
      title={mode === "edit" ? "Edit node" : "Node baru"}
      subtitle="Node adalah VPS tempat container server berjalan. Setelah dibuat, jalankan perintah pemasangan di VPS tersebut."
      back={{ href: "/admin/nodes", label: "Kembali ke daftar node" }}
      aside={
        <Card className="space-y-2 p-5 text-sm text-muted">
          <div className="font-display font-semibold text-fg">Panduan singkat</div>
          <p>RAM dan disk di sini adalah kapasitas yang boleh dialokasikan ke server pelanggan.</p>
          <p>Overalokasi (%) membuat panel menerima lebih banyak server daripada kapasitas fisik. Pakai dengan hati-hati.</p>
          <p>Batas unggah maksimal 95 MB karena Cloudflare membatasi 100 MB per request.</p>
        </Card>
      }
    >
      {loading ? (
        <p className="text-sm text-muted">Memuat data node…</p>
      ) : (
        <form onSubmit={submit} className="space-y-8">
          <Section title="Identitas" hint="Nama tampil di panel dan dipakai saat memilih node untuk server baru.">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Field label="Nama" className="sm:col-span-2">
                <Input required autoFocus value={v.name} onChange={(e) => set("name", e.target.value)} placeholder="node-jkt-1" />
              </Field>
              <Field label="Lokasi">
                <Select required value={v.locationId} onChange={(e) => set("locationId", e.target.value)}>
                  <option value="">— pilih lokasi —</option>
                  {locs.data?.locations.map((l) => <option key={l.id} value={l.id}>{l.short}</option>)}
                </Select>
              </Field>
              <Field label="Deskripsi (opsional)">
                <Input value={v.description} onChange={(e) => set("description", e.target.value)} placeholder="VPS 4 GB Jakarta" />
              </Field>
            </div>
          </Section>

          <Section title="Kapasitas" hint="Nilai dalam MB. Overalokasi dalam persen (0 = tanpa overalokasi).">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Field label="RAM total (MB)"><Input type="number" min={128} required value={v.memoryMb} onChange={(e) => set("memoryMb", Number(e.target.value))} /></Field>
              <Field label="Overalokasi RAM (%)"><Input type="number" min={0} max={500} value={v.memoryOverallocate} onChange={(e) => set("memoryOverallocate", Number(e.target.value))} /></Field>
              <Field label="Disk total (MB)"><Input type="number" min={512} required value={v.diskMb} onChange={(e) => set("diskMb", Number(e.target.value))} /></Field>
              <Field label="Overalokasi disk (%)"><Input type="number" min={0} max={500} value={v.diskOverallocate} onChange={(e) => set("diskOverallocate", Number(e.target.value))} /></Field>
              <Field label="Batas unggah (MB)" hint="Maks 95 (batas Cloudflare 100 MB)" className="sm:col-span-2">
                <Input type="number" min={1} max={95} value={v.uploadLimitMb} onChange={(e) => set("uploadLimitMb", Number(e.target.value))} />
              </Field>
            </div>
          </Section>

          <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
            <Button variant="ghost" onClick={() => router.push("/admin/nodes")}>Batal</Button>
            <Button type="submit" variant="primary" loading={busy}>{mode === "edit" ? "Simpan perubahan" : "Buat node"}</Button>
          </div>
        </form>
      )}
    </FormPage>
  );
}
