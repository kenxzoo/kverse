"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Field, Input, Select } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";

export default function Page() {
  const toast = useToast();
  const router = useRouter();
  const [f, setF] = React.useState({ email: "", username: "", password: "", role: "USER" as "ADMIN" | "USER" });
  const [busy, setBusy] = React.useState(false);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    try {
      await api("/api/admin/users", { method: "POST", body: f });
      toast.success("Pengguna dibuat");
      router.push("/admin/users");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
      setBusy(false);
    }
  };

  return (
    <FormPage title="Pengguna baru" subtitle="Buat akun admin atau pelanggan." back={{ href: "/admin/users", label: "Kembali ke daftar pengguna" }}>
      <form onSubmit={submit} className="space-y-8">
        <Section title="Akun">
          <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <Field label="Email"><Input type="email" autoFocus required value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></Field>
            <Field label="Username"><Input required value={f.username} onChange={(e) => setF({ ...f, username: e.target.value })} /></Field>
            <Field label="Password" hint="Minimal 12 karakter"><Input type="password" required autoComplete="new-password" value={f.password} onChange={(e) => setF({ ...f, password: e.target.value })} /></Field>
            <Field label="Role"><Select value={f.role} onChange={(e) => setF({ ...f, role: e.target.value as "ADMIN" | "USER" })}><option value="USER">Pelanggan</option><option value="ADMIN">Admin</option></Select></Field>
          </div>
        </Section>
        <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
          <Button variant="ghost" onClick={() => router.push("/admin/users")}>Batal</Button>
          <Button type="submit" variant="primary" loading={busy}>Buat pengguna</Button>
        </div>
      </form>
    </FormPage>
  );
}
