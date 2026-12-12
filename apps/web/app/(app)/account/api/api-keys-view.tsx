"use client";
import { KeyRound, Plus, Trash2 } from "lucide-react";
import * as React from "react";
import { CopyButton } from "@/components/copy-button";
import { PageHeader } from "@/components/page-header";
import { Button } from "@/components/ui/button";
import { Card, EmptyState, Skeleton } from "@/components/ui/card";
import { Field, Input, Select } from "@/components/ui/form";
import { Confirm, Modal } from "@/components/ui/modal";
import { Pill } from "@/components/ui/status-badge";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";

type Level = "none" | "read" | "write";
type Kind = "PLTA" | "PLTC";
interface KeyRow { id: string; name: string; kind: Kind; prefix: string; permissions: Record<string, Level>; createdAt: string; lastUsedAt: string | null }
interface Data { keys: KeyRow[]; catalog: Record<Kind, Record<string, Level[]>>; isAdmin: boolean }

const RES: Record<string, string> = {
  servers: "Server", nodes: "Node", locations: "Lokasi", nests: "Nest", eggs: "Egg", users: "Pengguna", power: "Kontrol daya server",
};
const LVL: Record<Level, string> = { none: "Tidak ada", read: "Baca", write: "Tulis" };
const KIND_HINT: Record<Kind, string> = {
  PLTA: "Admin. Akses ke data seluruh panel lewat /api/application (kompatibel Pterodactyl).",
  PLTC: "Pelanggan. Akses hanya ke server milik akun ini lewat /api/client (kompatibel Pterodactyl).",
};
const fmt = (iso: string | null) => (iso ? new Date(iso).toLocaleString("id-ID", { dateStyle: "medium", timeStyle: "short" }) : null);

export function ApiKeysView() {
  const toast = useToast();
  const [data, setData] = React.useState<Data | null>(null);
  const [createOpen, setCreateOpen] = React.useState(false);
  const [form, setForm] = React.useState<{ name: string; kind: Kind; perms: Record<string, Level> }>({ name: "", kind: "PLTC", perms: {} });
  const [busy, setBusy] = React.useState(false);
  const [created, setCreated] = React.useState<{ name: string; token: string } | null>(null);
  const [revoke, setRevoke] = React.useState<KeyRow | null>(null);

  const load = React.useCallback(async () => {
    try {
      setData(await api<Data>("/api/api-keys"));
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal memuat API key");
    }
  }, [toast]);
  React.useEffect(() => { void load(); }, [load]);

  const defaults = (kind: Kind, catalog: Data["catalog"]): Record<string, Level> =>
    Object.fromEntries(Object.keys(catalog[kind]).map((r) => [r, "none" as Level]));

  const openCreate = () => {
    if (!data) return;
    setForm({ name: "", kind: "PLTC", perms: defaults("PLTC", data.catalog) });
    setCreateOpen(true);
  };
  const changeKind = (kind: Kind) => {
    if (!data) return;
    setForm((f) => ({ ...f, kind, perms: defaults(kind, data.catalog) }));
  };

  const submit = async () => {
    if (busy) return;
    setBusy(true);
    try {
      const r = await api<{ token: string; key: { name: string } }>("/api/api-keys", {
        method: "POST",
        body: { name: form.name.trim(), kind: form.kind, permissions: form.perms },
      });
      setCreateOpen(false);
      setCreated({ name: r.key.name, token: r.token });
      await load();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal membuat API key");
    } finally {
      setBusy(false);
    }
  };

  const doRevoke = async () => {
    if (!revoke) return;
    try {
      await api(`/api/api-keys/${revoke.id}`, { method: "DELETE" });
      toast.success("API key dicabut");
      await load();
    } catch (e) {
      toast.error(e instanceof Error ? e.message : "Gagal mencabut API key");
    }
  };

  return (
    <>
      <PageHeader
        title="API Key"
        subtitle="Kunci untuk mengakses API kenverse (kompatibel Pterodactyl) dari skrip atau aplikasi Anda. Token hanya ditampilkan sekali saat dibuat."
        actions={<Button variant="primary" onClick={openCreate} disabled={!data}><Plus className="h-4 w-4" aria-hidden />Buat API key</Button>}
      />

      {!data && <div className="grid grid-cols-1 min-w-0 gap-3">{[0, 1].map((i) => <Skeleton key={i} className="h-24" />)}</div>}

      {data && data.keys.length === 0 && (
        <EmptyState
          icon={<KeyRound className="h-6 w-6" aria-hidden />}
          title="Belum ada API key"
          hint="Buat key untuk mengakses API. Pelanggan membuat PLTC; admin juga bisa membuat PLTA."
        />
      )}

      {data && data.keys.length > 0 && (
        <div className="grid grid-cols-1 min-w-0 gap-3">
          {data.keys.map((k) => {
            const granted = Object.entries(k.permissions).filter(([, l]) => l !== "none");
            return (
              <Card key={k.id} className="p-4">
                <div className="flex flex-wrap items-start justify-between gap-3">
                  <div className="min-w-0 flex-1">
                    <div className="flex flex-wrap items-center gap-2">
                      <span className="font-medium">{k.name}</span>
                      <Pill tone={k.kind === "PLTA" ? "info" : "muted"}>{k.kind}</Pill>
                    </div>
                    <code className="mt-1 block truncate font-mono text-xs text-muted">{k.prefix}••••••••••••••••••••••••••••</code>
                    <div className="mt-2 flex flex-wrap gap-1.5">
                      {granted.length === 0 && <span className="text-xs text-muted">Tidak ada izin</span>}
                      {granted.map(([r, l]) => <Pill key={r} tone={l === "write" ? "warn" : "ok"}>{RES[r] ?? r}: {LVL[l]}</Pill>)}
                    </div>
                    <div className="mt-2 text-xs text-muted">
                      Dibuat {fmt(k.createdAt)} · {k.lastUsedAt ? `terakhir dipakai ${fmt(k.lastUsedAt)}` : "belum pernah dipakai"}
                    </div>
                  </div>
                  <Button variant="ghost" size="sm" onClick={() => setRevoke(k)} aria-label={`Cabut API key ${k.name}`}>
                    <Trash2 className="h-3.5 w-3.5 text-red-400" aria-hidden />Cabut
                  </Button>
                </div>
              </Card>
            );
          })}
        </div>
      )}

      <Card className="mt-6 p-4 text-sm">
        <div className="font-medium">Cara pakai</div>
        <pre className="mt-2 overflow-x-auto rounded-lg bg-fg/5 p-3 text-xs"><code>{`curl -H "Authorization: Bearer <api-key>" \\
  https://<domain-panel>/api/client`}</code></pre>
        <p className="mt-2 text-muted">
          PLTC: <code>GET /api/client</code> (daftar server), <code>GET /api/client/servers/{"{identifier}"}</code>, <code>POST /api/client/servers/{"{identifier}"}/power</code> (body: <code>{`{"signal":"start"}`}</code>).
          PLTA: <code>GET /api/application/servers|nodes|locations|nests|eggs|users</code>, <code>POST /api/application/servers</code>, <code>POST /api/application/users</code>.
          Dokumentasi lengkap: docs/API.md.
        </p>
      </Card>

      <Modal open={createOpen} onClose={() => { if (!busy) setCreateOpen(false); }} title="Buat API key">
        {data && (
          <form onSubmit={(e) => { e.preventDefault(); void submit(); }} className="space-y-4">
            <Field label="Nama" hint="Untuk pengingat, misalnya: skrip bot WA">
              <Input value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} maxLength={60} autoFocus required disabled={busy} />
            </Field>
            <Field label="Jenis key" hint={KIND_HINT[form.kind]}>
              <Select value={form.kind} onChange={(e) => changeKind(e.target.value as Kind)} disabled={busy}>
                <option value="PLTC">PLTC · Pelanggan (server sendiri)</option>
                <option value="PLTA" disabled={!data.isAdmin}>PLTA · Admin {data.isAdmin ? "" : "(khusus admin)"}</option>
              </Select>
            </Field>
            <div className="space-y-3">
              <div className="text-sm font-medium">Izin per resource</div>
              {Object.keys(data.catalog[form.kind]).map((r) => (
                <Field key={r} label={RES[r] ?? r}>
                  <Select value={form.perms[r] ?? "none"} onChange={(e) => setForm({ ...form, perms: { ...form.perms, [r]: e.target.value as Level } })} disabled={busy}>
                    {data.catalog[form.kind][r].map((l) => <option key={l} value={l}>{LVL[l]}</option>)}
                  </Select>
                </Field>
              ))}
            </div>
            <div className="flex justify-end gap-2">
              <Button variant="ghost" onClick={() => setCreateOpen(false)} disabled={busy}>Batal</Button>
              <Button type="submit" variant="primary" loading={busy} disabled={busy || !form.name.trim()}>Buat key</Button>
            </div>
          </form>
        )}
      </Modal>

      <Modal open={!!created} onClose={() => setCreated(null)} title="API key dibuat">
        {created && (
          <div className="space-y-4">
            <p className="text-sm text-amber-400">Salin sekarang. Token ini tidak akan ditampilkan lagi. Jika hilang, cabut lalu buat ulang.</p>
            <code className="block break-all rounded-lg bg-fg/5 p-3 font-mono text-xs">{created.token}</code>
            <div className="flex justify-end"><CopyButton text={created.token} label="Salin token" /></div>
          </div>
        )}
      </Modal>

      <Confirm
        open={!!revoke}
        danger
        title="Cabut API key?"
        message={<>Key <b>{revoke?.name}</b> tidak bisa dipakai lagi. Skrip yang memakainya akan gagal.</>}
        confirmLabel="Cabut"
        onClose={() => setRevoke(null)}
        onConfirm={doRevoke}
      />
    </>
  );
}
