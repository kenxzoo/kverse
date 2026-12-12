"use client";
import { Plus, X } from "lucide-react";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Card, Skeleton } from "@/components/ui/card";
import { Checkbox, Field, Input, Select, Textarea } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface Var {
  name: string;
  description: string;
  envKey: string;
  defaultValue: string;
  rules: { type: string; required: boolean; min?: number; max?: number; regex?: string; options?: string[] };
  userViewable: boolean;
  userEditable: boolean;
}
interface EggDTO {
  id: string;
  name: string;
  description: string | null;
  author: string | null;
  nestId: string | null;
  dockerImage: string;
  startup: string;
  stopType: "COMMAND" | "SIGNAL";
  stopValue: string;
  startupDoneRegex: string | null;
  installImage: string | null;
  installScript: string | null;
  fileDenylist: string[];
  variables: (Omit<Var, "description"> & { description: string | null })[];
}

const blankVar = (): Var => ({ name: "", description: "", envKey: "", defaultValue: "", rules: { type: "string", required: false }, userViewable: true, userEditable: false });
const blank = () => ({
  name: "",
  description: "",
  author: "",
  nestId: "",
  dockerImage: "",
  startup: "",
  stopType: "COMMAND" as "COMMAND" | "SIGNAL",
  stopValue: "stop",
  startupDoneRegex: "",
  installImage: "",
  installScript: "",
  fileDenylist: "",
  variables: [] as Var[],
});
type FormValues = ReturnType<typeof blank>;

/** Form egg: dipakai untuk halaman "Egg baru" dan "Edit egg". */
export function EggForm({ mode, id }: { mode: "create" | "edit"; id?: string }) {
  const toast = useToast();
  const router = useRouter();
  const nests = useApi<{ nests: { id: string; name: string }[] }>("/api/admin/nests");
  const eggs = useApi<{ eggs: EggDTO[] }>(mode === "edit" ? "/api/admin/eggs" : null);
  const [v, setV] = React.useState<FormValues>(blank());
  const [ready, setReady] = React.useState(mode === "create");
  const [busy, setBusy] = React.useState(false);

  React.useEffect(() => {
    if (mode !== "edit" || ready || !eggs.data) return;
    const e = eggs.data.eggs.find((x) => x.id === id);
    if (!e) return;
    setV({
      name: e.name,
      description: e.description ?? "",
      author: e.author ?? "",
      nestId: e.nestId ?? "",
      dockerImage: e.dockerImage,
      startup: e.startup,
      stopType: e.stopType,
      stopValue: e.stopValue,
      startupDoneRegex: e.startupDoneRegex ?? "",
      installImage: e.installImage ?? "",
      installScript: e.installScript ?? "",
      fileDenylist: e.fileDenylist.join(", "),
      variables: e.variables.map((x) => ({ ...x, description: x.description ?? "", rules: { type: "string", required: false, ...(x.rules as object) } })),
    });
    setReady(true);
  }, [mode, id, eggs.data, ready]);

  const up = (patch: Partial<FormValues>) => setV((x) => ({ ...x, ...patch }));
  const upVar = (i: number, patch: Partial<Var>) => setV((x) => ({ ...x, variables: x.variables.map((y, j) => (j === i ? { ...y, ...patch } : y)) }));

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      const body = {
        name: v.name,
        description: v.description || null,
        author: v.author || null,
        nestId: v.nestId || null,
        dockerImage: v.dockerImage,
        startup: v.startup,
        stopType: v.stopType,
        stopValue: v.stopValue,
        startupDoneRegex: v.startupDoneRegex || null,
        installImage: v.installImage || null,
        installScript: v.installScript || null,
        fileDenylist: v.fileDenylist.split(",").map((s) => s.trim()).filter(Boolean),
        variables: v.variables.map((x) => ({
          ...x,
          description: x.description || null,
          rules: { ...x.rules, options: x.rules.type === "enum" ? x.rules.options ?? [] : undefined, regex: x.rules.regex || undefined },
        })),
      };
      await api(mode === "edit" ? `/api/admin/eggs/${id}` : "/api/admin/eggs", { method: mode === "edit" ? "PATCH" : "POST", body });
      toast.success("Egg disimpan");
      router.push("/admin/eggs");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal menyimpan egg");
      setBusy(false);
    }
  };

  if (mode === "edit" && !ready) {
    return <FormPage title="Edit egg" back={{ href: "/admin/eggs", label: "Kembali ke daftar egg" }}><Skeleton className="h-64" /></FormPage>;
  }

  return (
    <FormPage
      title={mode === "edit" ? `Edit egg: ${v.name}` : "Egg baru"}
      subtitle="Egg adalah template server: image Docker, perintah startup, dan variabel. Egg dikelompokkan dalam nest."
      back={{ href: "/admin/eggs", label: "Kembali ke daftar egg" }}
    >
      <form onSubmit={submit} className="space-y-8">
        <Section title="Identitas" hint="Nest menentukan pengelompokan egg, mis. Minecraft atau Bot WhatsApp.">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Nest">
              <Select value={v.nestId} onChange={(e) => up({ nestId: e.target.value })}>
                <option value="">Tanpa nest</option>
                {nests.data?.nests.map((n) => <option key={n.id} value={n.id}>{n.name}</option>)}
              </Select>
            </Field>
            <Field label="Nama egg"><Input required autoFocus value={v.name} onChange={(e) => up({ name: e.target.value })} placeholder="Paper 1.21" /></Field>
            <Field label="Author (opsional)"><Input value={v.author} onChange={(e) => up({ author: e.target.value })} placeholder="kenxzo" /></Field>
            <Field label="Deskripsi" className="sm:col-span-2"><Input value={v.description} onChange={(e) => up({ description: e.target.value })} /></Field>
          </div>
        </Section>

        <Section title="Runtime">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Image Docker" className="sm:col-span-2"><Input required value={v.dockerImage} onChange={(e) => up({ dockerImage: e.target.value })} placeholder="node:20-bookworm-slim" /></Field>
            <Field label="Startup command" hint="Pakai {{VARIABEL}}, mis. node {{MAIN_FILE}}. Nilai dikutip aman." className="sm:col-span-2">
              <Textarea required className="font-mono text-xs" value={v.startup} onChange={(e) => up({ startup: e.target.value })} />
            </Field>
            <Field label="Cara berhenti">
              <Select value={v.stopType} onChange={(e) => up({ stopType: e.target.value as "COMMAND" | "SIGNAL" })}>
                <option value="COMMAND">Perintah (stdin)</option>
                <option value="SIGNAL">Sinyal</option>
              </Select>
            </Field>
            <Field label={v.stopType === "COMMAND" ? "Perintah" : "Sinyal"}>
              <Input required value={v.stopValue} onChange={(e) => up({ stopValue: e.target.value })} placeholder={v.stopType === "COMMAND" ? "stop" : "SIGTERM"} />
            </Field>
            <Field label="Regex status RUNNING" hint="Kosong = langsung RUNNING setelah start" className="sm:col-span-2">
              <Input value={v.startupDoneRegex} onChange={(e) => up({ startupDoneRegex: e.target.value })} placeholder="\]: Done \(" />
            </Field>
          </div>
        </Section>

        <Section title="Instalasi" hint="Skrip sh yang dijalankan sekali di container instalasi saat server dibuat.">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Image instalasi"><Input value={v.installImage} onChange={(e) => up({ installImage: e.target.value })} placeholder="alpine:3.20" /></Field>
            <Field label="Path terlarang (koma)" hint="Glob relatif root server"><Input value={v.fileDenylist} onChange={(e) => up({ fileDenylist: e.target.value })} placeholder="*.key, .ssh" /></Field>
            <Field label="Skrip instalasi" className="sm:col-span-2"><Textarea className="min-h-[160px] font-mono text-xs" value={v.installScript} onChange={(e) => up({ installScript: e.target.value })} /></Field>
          </div>
        </Section>

        <Section title="Variabel" hint="Nilai yang bisa diatur saat membuat server. Aturan mengikuti format Pterodactyl saat diekspor.">
          <div className="space-y-3">
            {v.variables.map((x, i) => (
              <Card key={i} className="grid grid-cols-1 gap-3 p-4 sm:grid-cols-6">
                <Field label="Nama" className="sm:col-span-2"><Input value={x.name} onChange={(e) => upVar(i, { name: e.target.value })} /></Field>
                <Field label="ENV key" className="sm:col-span-2"><Input value={x.envKey} onChange={(e) => upVar(i, { envKey: e.target.value.toUpperCase() })} placeholder="MAIN_FILE" /></Field>
                <Field label="Default" className="sm:col-span-2"><Input value={x.defaultValue} onChange={(e) => upVar(i, { defaultValue: e.target.value })} /></Field>
                <Field label="Tipe">
                  <Select value={x.rules.type} onChange={(e) => upVar(i, { rules: { ...x.rules, type: e.target.value } })}>
                    <option value="string">string</option><option value="number">number</option><option value="boolean">boolean</option><option value="enum">enum</option>
                  </Select>
                </Field>
                <Field label={x.rules.type === "enum" ? "Opsi (koma)" : "Regex"} className="sm:col-span-3">
                  <Input
                    value={x.rules.type === "enum" ? (x.rules.options ?? []).join(",") : x.rules.regex ?? ""}
                    onChange={(e) => upVar(i, { rules: x.rules.type === "enum" ? { ...x.rules, options: e.target.value.split(",").map((s) => s.trim()).filter(Boolean) } : { ...x.rules, regex: e.target.value } })}
                  />
                </Field>
                <div className="flex flex-col justify-end gap-2 sm:col-span-2">
                  <Checkbox label="Wajib diisi" checked={x.rules.required} onChange={(e) => upVar(i, { rules: { ...x.rules, required: e.target.checked } })} />
                  <Checkbox label="Pelanggan boleh ubah" checked={x.userEditable} onChange={(e) => upVar(i, { userEditable: e.target.checked })} />
                </div>
                <div className="flex justify-end sm:col-span-6">
                  <Button size="sm" variant="ghost" onClick={() => up({ variables: v.variables.filter((_, j) => j !== i) })}><X className="h-3.5 w-3.5" />Hapus variabel</Button>
                </div>
              </Card>
            ))}
            <Button size="sm" onClick={() => up({ variables: [...v.variables, blankVar()] })}><Plus className="h-3.5 w-3.5" />Tambah variabel</Button>
          </div>
        </Section>

        <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
          <Button variant="ghost" onClick={() => router.push("/admin/eggs")}>Batal</Button>
          <Button type="submit" variant="primary" loading={busy}>Simpan egg</Button>
        </div>
      </form>
    </FormPage>
  );
}
