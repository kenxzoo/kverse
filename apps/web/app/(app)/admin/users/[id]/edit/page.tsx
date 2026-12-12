"use client";
import { useRouter } from "next/navigation";
import * as React from "react";
import { FormPage, Section } from "@/components/form-page";
import { Button } from "@/components/ui/button";
import { Checkbox, Field, Input, Select } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface U { id: string; username: string; email: string; role: "ADMIN" | "USER" }

export default function Page({ params }: { params: { id: string } }) {
  const toast = useToast();
  const router = useRouter();
  const users = useApi<{ users: U[] }>("/api/admin/users");
  const u = users.data?.users.find((x) => x.id === params.id);
  const [f, setF] = React.useState<{ role: "ADMIN" | "USER"; password: string; resetTotp: boolean; unlock: boolean } | null>(null);
  const [busy, setBusy] = React.useState(false);

  // Isi form sekali saat data pengguna tiba.
  React.useEffect(() => {
    if (u && !f) setF({ role: u.role, password: "", resetTotp: false, unlock: false });
  }, [u, f]);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!f) return;
    setBusy(true);
    try {
      await api(`/api/admin/users/${params.id}`, {
        method: "PATCH",
        body: { role: f.role, ...(f.password ? { password: f.password } : {}), ...(f.resetTotp ? { resetTotp: true } : {}), ...(f.unlock ? { unlock: true } : {}) },
      });
      toast.success("Pengguna diperbarui");
      router.push("/admin/users");
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal");
      setBusy(false);
    }
  };

  return (
    <FormPage title={u ? `Edit ${u.username}` : "Edit pengguna"} subtitle={u?.email} back={{ href: "/admin/users", label: "Kembali ke daftar pengguna" }}>
      {!u || !f ? (
        <p className="text-sm text-muted">{users.loading ? "Memuat…" : "Pengguna tidak ditemukan."}</p>
      ) : (
        <form onSubmit={submit} className="space-y-8">
          <Section title="Peran & akses">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Field label="Role"><Select value={f.role} onChange={(e) => setF({ ...f, role: e.target.value as "ADMIN" | "USER" })}><option value="USER">Pelanggan</option><option value="ADMIN">Admin</option></Select></Field>
            </div>
          </Section>
          <Section title="Keamanan" hint="Kosongkan password bila tidak diubah. Mengganti password mencabut semua sesi pengguna ini.">
            <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Field label="Password baru"><Input type="password" autoComplete="new-password" value={f.password} onChange={(e) => setF({ ...f, password: e.target.value })} /></Field>
            </div>
            <div className="space-y-3 pt-2">
              <Checkbox label="Reset 2FA" checked={f.resetTotp} onChange={(e) => setF({ ...f, resetTotp: e.target.checked })} />
              <Checkbox label="Buka kunci akun" checked={f.unlock} onChange={(e) => setF({ ...f, unlock: e.target.checked })} />
            </div>
          </Section>
          <div className="flex flex-col-reverse gap-2 border-t border-fg/10 pt-5 sm:flex-row sm:justify-end">
            <Button variant="ghost" onClick={() => router.push("/admin/users")}>Batal</Button>
            <Button type="submit" variant="primary" loading={busy}>Simpan perubahan</Button>
          </div>
        </form>
      )}
    </FormPage>
  );
}
