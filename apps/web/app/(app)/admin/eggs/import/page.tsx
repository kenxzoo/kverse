"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Select } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

/** Impor egg: unggah file .json format Pterodactyl (PTDL_v1/v2). Validasi dilakukan di server. */
export default function Page() {
  const toast = useToast();
  const router = useRouter();
  const nests = useApi<{ nests: { id: string; name: string }[] }>("/api/admin/nests");
  const [fileName, setFileName] = React.useState("");
  const [json, setJson] = React.useState<unknown>(null);
  const [parseError, setParseError] = React.useState<string | null>(null);
  const [nestId, setNestId] = React.useState("");
  const [busy, setBusy] = React.useState(false);
  const [done, setDone] = React.useState<{ id: string; name: string } | null>(null);

  const onFile = async (f: File | undefined) => {
    setDone(null);
    setJson(null);
    setParseError(null);
    if (!f) return;
    setFileName(f.name);
    try {
      const text = await f.text();
      if (text.length > 1_900_000) throw new Error("file terlalu besar (maks ±1,9 MB)");
      setJson(JSON.parse(text));
    } catch (e) {
      setParseError(e instanceof Error ? `Bukan JSON yang valid: ${e.message}` : "Bukan JSON yang valid");
    }
  };

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!json) return;
    setBusy(true);
    try {
      const r = await api<{ egg: { id: string; name: string } }>("/api/admin/eggs/import", { method: "POST", body: { nestId: nestId || null, ptdl: json } });
      setDone(r.egg);
      toast.success(`Egg "${r.egg.name}" diimpor`);
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Impor gagal");
    } finally {
      setBusy(false);
    }
  };

  return (
    <FormPage
      title="Impor egg (JSON)"
      subtitle="Unggah file egg Pterodactyl (PTDL_v1 atau PTDL_v2). Sama persis dengan file yang diekspor dari Pterodactyl."
      back={{ href: "/admin/eggs", label: "Kembali ke daftar egg" }}
      aside={
        <Card className="space-y-2 p-5 text-sm text-muted">
          <div className="font-display font-semibold text-fg">Yang dikonversi</div>
          <p>Nama, deskripsi, image Docker, startup, cara berhenti, regex status, skrip instalasi, dan path terlarang.</p>
          <p>Variabel beserta aturannya (<span className="font-mono">required|string|max:20</span> dsb.) diterjemahkan ke aturan kenverse.</p>
        </Card>
      }
    >
      {done ? (
        <div className="space-y-4">
          <p className="text-sm">Egg <b>{done.name}</b> berhasil diimpor.</p>
          <div className="flex flex-wrap gap-2">
            <Button variant="primary" onClick={() => router.push(`/admin/eggs/${done.id}/edit`)}>Buka & periksa egg</Button>
            <Button onClick={() => router.push("/admin/eggs")}>Kembali ke daftar egg</Button>
          </div>
        </div>
      ) : (
        <form onSubmit={submit} className="space-y-8">
          <Section title="Berkas">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Field label="File JSON egg" hint={fileName ? `Dipilih: ${fileName}` : "Pilih file .json"} className="sm:col-span-2">
                <input
                  type="file"
                  accept="application/json,.json"
                  className="field file:mr-3 file:rounded-lg file:border-0 file:bg-neon-cyan/15 file:px-3 file:py-1.5 file:text-sm file:font-medium file:text-neon-cyan"
                  onChange={(e) => void onFile(e.target.files?.[0])}
                />
              </Field>
              {parseError && <p role="alert" className="rounded-lg border border-red-500/40 bg-red-500/10 px-3 py-2 text-sm text-red-300 sm:col-span-2">{parseError}</p>}
              {json !== null && !parseError && <p className="rounded-lg border border-emerald-500/30 bg-emerald-500/10 px-3 py-2 text-sm text-emerald-300 sm:col-span-2">JSON terbaca. Lanjutkan untuk memvalidasi dan menyimpan egg.</p>}
            </div>
          </Section>
          <Section title="Tujuan">
            <Field label="Masukkan ke nest">
              <Select value={nestId} onChange={(e) => setNestId(e.target.value)}>
                <option value="">Tanpa nest</option>
                {nests.data?.nests.map((n) => <option key={n.id} value={n.id}>{n.name}</option>)}
              </Select>
            </Field>
          </Section>
          <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
            <Button variant="ghost" onClick={() => router.push("/admin/eggs")}>Batal</Button>
            <Button type="submit" variant="primary" loading={busy} disabled={!json || !!parseError}>Impor egg</Button>
          </div>
        </form>
      )}
    </FormPage>
  );
}
