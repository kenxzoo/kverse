"use client";
import { KeyRound, ShieldCheck, ShieldOff } from "lucide-react";
import * as React from "react";
import { CopyButton } from "@/components/copy-button";
import { PageHeader } from "@/components/page-header";
import { Button } from "@/components/ui/button";
import { Card } from "@/components/ui/card";
import { Field, Input } from "@/components/ui/form";
import { Pill } from "@/components/ui/status-badge";
import { useToast } from "@/components/ui/toast";
import { useUser } from "@/components/user-context";
import { api } from "@/lib/client";

export function AccountView() {
  const user = useUser();
  const toast = useToast();
  const [enabled, setEnabled] = React.useState(user.totpEnabled);
  const [setup, setSetup] = React.useState<null | { secret: string; qr: string }>(null);
  const [code, setCode] = React.useState("");
  const [recovery, setRecovery] = React.useState<string[] | null>(null);
  const [pw, setPw] = React.useState({ current: "", next: "" });
  const [dis, setDis] = React.useState({ password: "", code: "" });
  const [busy, setBusy] = React.useState<string | null>(null);

  const wrap = async (k: string, fn: () => Promise<void>) => {
    setBusy(k);
    try { await fn(); } catch (e) { toast.error(e instanceof Error ? e.message : "Gagal"); } finally { setBusy(null); }
  };

  return (
    <>
      <PageHeader title="Akun & keamanan" subtitle={`${user.username} · ${user.email}`} />
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        <Card className="space-y-4 p-5">
          <div className="flex items-center justify-between"><h2 className="font-display text-lg font-semibold">Autentikasi dua faktor (TOTP)</h2>{enabled ? <Pill tone="ok"><ShieldCheck className="h-3 w-3" />Aktif</Pill> : <Pill><ShieldOff className="h-3 w-3" />Nonaktif</Pill>}</div>
          {!enabled && !setup && <><p className="text-sm text-muted">Tambahkan lapisan keamanan dengan aplikasi autentikator (Google Authenticator, Authy, dll).</p><Button variant="primary" loading={busy === "setup"} onClick={() => wrap("setup", async () => setSetup(await api("/api/auth/2fa/setup", { method: "POST" })))}>Aktifkan 2FA</Button></>}
          {!enabled && setup && (
            <form className="space-y-4" onSubmit={(e) => { e.preventDefault(); void wrap("enable", async () => { const r = await api<{ recoveryCodes: string[] }>("/api/auth/2fa/enable", { method: "POST", body: { code } }); setRecovery(r.recoveryCodes); setEnabled(true); setSetup(null); setCode(""); toast.success("2FA aktif"); }); }}>
              <p className="text-sm text-muted">Pindai QR berikut, lalu masukkan kode 6 digit.</p>
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={setup.qr} alt="QR code 2FA" width={192} height={192} className="rounded-xl bg-white p-2" />
              <div className="flex items-center gap-2 font-mono text-xs"><span className="break-all">{setup.secret}</span><CopyButton text={setup.secret} /></div>
              <Field label="Kode dari aplikasi"><Input inputMode="numeric" maxLength={6} value={code} onChange={(e) => setCode(e.target.value)} placeholder="123456" required /></Field>
              <Button type="submit" variant="primary" loading={busy === "enable"}>Verifikasi &amp; aktifkan</Button>
            </form>
          )}
          {recovery && (
            <div className="space-y-2 rounded-xl border border-amber-400/30 bg-amber-400/10 p-4">
              <div className="flex items-center gap-2 text-sm font-medium text-amber-300"><KeyRound className="h-4 w-4" />Kode pemulihan (tampil sekali)</div>
              <div className="grid grid-cols-2 gap-1 font-mono text-sm">{recovery.map((c) => <span key={c}>{c}</span>)}</div>
              <CopyButton text={recovery.join("\n")} label="Salin semua" />
            </div>
          )}
          {enabled && !recovery && (
            <form className="space-y-3" onSubmit={(e) => { e.preventDefault(); void wrap("disable", async () => { await api("/api/auth/2fa/disable", { method: "POST", body: dis }); setEnabled(false); setDis({ password: "", code: "" }); toast.success("2FA dinonaktifkan"); }); }}>
              <p className="text-sm text-muted">Untuk menonaktifkan, konfirmasi dengan password dan kode saat ini.</p>
              <Field label="Password"><Input type="password" required value={dis.password} onChange={(e) => setDis({ ...dis, password: e.target.value })} autoComplete="current-password" /></Field>
              <Field label="Kode 2FA"><Input inputMode="numeric" maxLength={6} required value={dis.code} onChange={(e) => setDis({ ...dis, code: e.target.value })} /></Field>
              <Button type="submit" variant="danger" loading={busy === "disable"}>Nonaktifkan 2FA</Button>
            </form>
          )}
        </Card>

        <Card className="p-5">
          <h2 className="mb-4 font-display text-lg font-semibold">Ganti password</h2>
          <form className="space-y-4" onSubmit={(e) => { e.preventDefault(); void wrap("pw", async () => { await api("/api/auth/password", { method: "POST", body: pw }); setPw({ current: "", next: "" }); toast.success("Password diganti. Sesi lain dicabut."); }); }}>
            <Field label="Password saat ini"><Input type="password" required autoComplete="current-password" value={pw.current} onChange={(e) => setPw({ ...pw, current: e.target.value })} /></Field>
            <Field label="Password baru" hint="Minimal 12 karakter"><Input type="password" required autoComplete="new-password" value={pw.next} onChange={(e) => setPw({ ...pw, next: e.target.value })} /></Field>
            <Button type="submit" variant="primary" loading={busy === "pw"}>Simpan password</Button>
          </form>
        </Card>
      </div>
    </>
  );
}
