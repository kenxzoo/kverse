"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Field, Input } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";

export default function Page() {
  const toast = useToast();
  const router = useRouter();
  const [f, setF] = React.useState({ short: "", description: "" });
  const [busy, setBusy] = React.useState(false);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      await api("/api/admin/locations", { method: "POST", body: { short: f.short, description: f.description || null } });
      toast.success("Lokasi dibuat");
      router.push("/admin/locations");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
      setBusy(false);
    }
  };

  return (
    <FormPage title="Lokasi baru" subtitle="Lokasi mengelompokkan node. Gunakan kode singkat yang mudah dibaca, mis. id-jkt." back={{ href: "/admin/locations", label: "Kembali ke daftar lokasi" }}>
      <form onSubmit={submit} className="space-y-6">
        <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
          <Field label="Kode singkat" hint="Huruf kecil, angka, dan strip" className="sm:col-span-1">
            <Input required autoFocus value={f.short} onChange={(e) => setF({ ...f, short: e.target.value })} placeholder="id-jkt" pattern="[a-z0-9][a-z0-9-]{1,31}" />
          </Field>
          <Field label="Deskripsi" className="sm:col-span-1">
            <Input value={f.description} onChange={(e) => setF({ ...f, description: e.target.value })} placeholder="Jakarta, Indonesia" />
          </Field>
        </div>
        <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
          <Button variant="ghost" onClick={() => router.push("/admin/locations")}>Batal</Button>
          <Button type="submit" variant="primary" loading={busy}>Simpan lokasi</Button>
        </div>
      </form>
    </FormPage>
  );
}
