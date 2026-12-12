"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Field, Input, Textarea } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";

export default function Page() {
  const toast = useToast();
  const router = useRouter();
  const [f, setF] = React.useState({ name: "", description: "", author: "" });
  const [busy, setBusy] = React.useState(false);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      await api("/api/admin/nests", { method: "POST", body: { name: f.name, description: f.description || null, author: f.author || null } });
      toast.success("Nest dibuat");
      router.push("/admin/eggs");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
      setBusy(false);
    }
  };

  return (
    <FormPage title="Nest baru" subtitle="Nest mengelompokkan egg, mis. Minecraft atau Bot WhatsApp." back={{ href: "/admin/eggs", label: "Kembali ke daftar egg" }}>
      <form onSubmit={submit} className="space-y-6">
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
          <Field label="Nama nest" className="sm:col-span-2"><Input required autoFocus value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} placeholder="Minecraft" /></Field>
          <Field label="Author (opsional)"><Input value={f.author} onChange={(e) => setF({ ...f, author: e.target.value })} placeholder="kenxzo" /></Field>
          <Field label="Deskripsi (opsional)" className="sm:col-span-2"><Textarea value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} /></Field>
        </div>
        <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
          <Button variant="ghost" onClick={() => router.push("/admin/eggs")}>Batal</Button>
          <Button type="submit" variant="primary" loading={busy}>Simpan nest</Button>
        </div>
      </form>
    </FormPage>
  );
}
