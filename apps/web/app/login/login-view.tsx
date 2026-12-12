"use client";
import { KeyRound, Lock, User } from "lucide-react";
import * as React from "react";
import { CinematicBg } from "@/components/cinematic-bg";
import { LogoMark } from "@/components/logo";
import { ThemeToggle } from "@/components/theme";
import { Button } from "@/components/ui/button";
import { Field, Input } from "@/components/ui/form";
import { useToast } from "@/components/ui/toast";
import { api, useApi } from "@/lib/client";

export function LoginView() {
  const toast = useToast();
  const cfg = useApi<{ allowRegistration: boolean }>("/api/auth/config");
  const [mode, setMode] = React.useState<"login" | "register">("login");
  const [identifier, setIdentifier] = React.useState("");
  const [email, setEmail] = React.useState("");
  const [password, setPassword] = React.useState("");
  const [totp, setTotp] = React.useState("");
  const [needTotp, setNeedTotp] = React.useState(false);
  const [busy, setBusy] = React.useState(false);
  const [error, setError] = React.useState<string | null>(null);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault();
    setBusy(true);
    setError(null);
    try {
      if (mode === "register") {
        await api("/api/auth/register", { method: "POST", body: { email, username: identifier, password } });
        toast.success("Akun dibuat. Silakan masuk.");
        setMode("login");
        setPassword("");
      } else {
        const r = await api<{ needTotp?: boolean }>("/api/auth/login", { method: "POST", body: { identifier, password, totp: needTotp ? totp : undefined } });
        if (r.needTotp) {
          setNeedTotp(true);
          toast.info("Masukkan kode 2FA dari aplikasi autentikator.");
        } else {
          location.href = "/dashboard";
        }
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : "Gagal");
    } finally {
      setBusy(false);
    }
  };

  return (
    <div className="relative min-h-[100dvh]">
      <CinematicBg />
      <div className="absolute right-4 top-4 z-10"><ThemeToggle /></div>

      <main className="relative z-10 mx-auto flex min-h-[100dvh] w-full max-w-md flex-col justify-center px-4 py-12 sm:px-6">
        <div className="mb-8 flex items-center gap-3">
          <LogoMark size={44} />
          <div>
            <div className="font-display text-xl font-bold leading-tight">Kenverse Server Container</div>
            <div className="text-xs text-muted">Panel pengelolaan server</div>
          </div>
        </div>

        <section className="glass rounded-2xl p-6 sm:p-8" aria-labelledby="login-title">
          <h1 id="login-title" className="font-display text-2xl font-semibold">{mode === "login" ? "Masuk" : "Buat akun"}</h1>
          <p className="mb-6 mt-1.5 text-sm text-muted">{mode === "login" ? "Gunakan email atau username dan password akun kamu." : "Daftar sebagai pengguna baru."}</p>
          <form onSubmit={submit} className="space-y-4" noValidate>
            {mode === "register" && (
              <Field label="Email"><Input type="email" autoComplete="email" required value={email} onChange={(e) => setEmail(e.target.value)} placeholder="kamu@contoh.com" /></Field>
            )}
            <Field label={mode === "login" ? "Email atau username" : "Username"}>
              <div className="relative"><User className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted" /><Input className="pl-9" autoComplete="username" required value={identifier} onChange={(e) => setIdentifier(e.target.value)} disabled={needTotp} /></div>
            </Field>
            <Field label="Password" hint={mode === "register" ? "Minimal 12 karakter" : undefined}>
              <div className="relative"><Lock className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted" /><Input className="pl-9" type="password" autoComplete={mode === "login" ? "current-password" : "new-password"} required value={password} onChange={(e) => setPassword(e.target.value)} disabled={needTotp} /></div>
            </Field>
            {needTotp && (
              <Field label="Kode 2FA atau kode pemulihan">
                <div className="relative"><KeyRound className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-muted" /><Input className="pl-9 tracking-widest" inputMode="numeric" autoComplete="one-time-code" autoFocus value={totp} onChange={(e) => setTotp(e.target.value)} placeholder="123456" /></div>
              </Field>
            )}
            {error && <p role="alert" className="rounded-lg border border-red-500/40 bg-red-500/10 px-3 py-2 text-sm text-red-300">{error}</p>}
            <Button type="submit" variant="primary" size="lg" className="w-full" loading={busy}>
              {mode === "login" ? (needTotp ? "Verifikasi" : "Masuk") : "Daftar"}
            </Button>
          </form>
          {cfg.data?.allowRegistration && (
            <button className="mt-5 w-full text-center text-sm text-muted transition-colors hover:text-fg" onClick={() => { setMode(mode === "login" ? "register" : "login"); setError(null); setNeedTotp(false); }}>
              {mode === "login" ? "Belum punya akun? Daftar" : "Sudah punya akun? Masuk"}
            </button>
          )}
        </section>
        <p className="mt-6 text-center text-xs text-muted">Kenverse Server Container</p>
      </main>
    </div>
  );
}
