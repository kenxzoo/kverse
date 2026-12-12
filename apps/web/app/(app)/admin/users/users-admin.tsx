"use client";
import { Pencil, Plus, Trash2, Users } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { PageHeader } from "@/components/page-header";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { Confirm } from "@/components/ui/modal";
import { Pill } from "@/components/ui/status-badge";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

interface U { id: string; email: string; username: string; role: "ADMIN" | "USER"; totpEnabled: boolean; createdAt: string; lockedUntil: string | null; _count: { servers: number } }

export function UsersAdmin() {
  const toast = useToast();
  const { data, loading, reload } = useApi<{ users: U[] }>("/api/admin/users");
  const [del, setDel] = React.useState<U | null>(null);

  return (
    <>
      <PageHeader
        title="Pengguna"
        subtitle="Akun admin dan pelanggan."
        actions={
          <Link href="/admin/users/new" className="inline-flex h-10 items-center gap-2 rounded-xl bg-neon-cyan px-4 text-sm font-semibold text-[#041014] hover:bg-[#5ff7ff]">
            <Plus className="h-4 w-4" />Pengguna baru
          </Link>
        }
      />
      {loading ? (
        <Skeleton className="h-48" />
      ) : !data?.users.length ? (
        <EmptyState icon={<Users className="mx-auto h-10 w-10" />} title="Belum ada pengguna" />
      ) : (
        <Card className="overflow-x-auto">
          <table className="w-full min-w-[640px] text-sm">
            <thead className="text-left text-xs uppercase tracking-wide text-muted">
              <tr><th className="p-3">Username</th><th className="p-3">Email</th><th className="p-3">Role</th><th className="p-3">2FA</th><th className="p-3">Server</th><th className="p-3 text-right">Aksi</th></tr>
            </thead>
            <tbody>
              {data.users.map((u) => (
                <tr key={u.id} className="border-t border-fg/5 hover:bg-fg/[0.03]">
                  <td className="p-3 font-medium">{u.username}{u.lockedUntil && new Date(u.lockedUntil) > new Date() && <Pill tone="bad" className="ml-2">terkunci</Pill>}</td>
                  <td className="p-3 text-muted">{u.email}</td>
                  <td className="p-3"><Pill tone={u.role === "ADMIN" ? "info" : "muted"}>{u.role === "ADMIN" ? "Admin" : "Pelanggan"}</Pill></td>
                  <td className="p-3">{u.totpEnabled ? <Pill tone="ok">aktif</Pill> : <Pill>off</Pill>}</td>
                  <td className="p-3">{u._count.servers}</td>
                  <td className="p-3 text-right">
                    <div className="inline-flex gap-1">
                      <Link href={`/admin/users/${u.id}/edit`} aria-label={`Edit ${u.username}`} className="inline-flex h-9 w-9 items-center justify-center rounded-xl hover:bg-fg/10"><Pencil className="h-4 w-4" /></Link>
                      <button onClick={() => setDel(u)} aria-label={`Hapus ${u.username}`} className="inline-flex h-9 w-9 items-center justify-center rounded-xl text-red-400 hover:bg-red-500/10"><Trash2 className="h-4 w-4" /></button>
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}
      <Confirm
        open={!!del}
        danger
        title="Hapus pengguna?"
        message={<>Akun <b>{del?.username}</b> akan dihapus (harus tanpa server).</>}
        confirmLabel="Hapus"
        onClose={() => setDel(null)}
        onConfirm={async () => {
          try {
            await api(`/api/admin/users/${del!.id}`, { method: "DELETE" });
            void reload();
            toast.success("Dihapus");
          } catch (e) {
            toast.error(e instanceof Error ? e.message : "Gagal");
            throw e;
          }
        }}
      />
    </>
  );
}
