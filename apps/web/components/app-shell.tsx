"use client";
import { AnimatePresence, motion } from "framer-motion";
import { ChevronsLeft, ChevronsRight, FileClock, Globe2, KeyRound, LayoutDashboard, LogOut, Menu, MapPin, Search, Server, ShieldCheck, Egg, Users, UserCircle, X, HardDrive } from "lucide-react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import * as React from "react";
import type { Me } from "@/lib/types";
import { api } from "@/lib/client";
import { APP_VERSION } from "@/lib/version";
import { cn } from "@/lib/utils";
import { CommandPalette } from "./command-palette";
import { Logo } from "./logo";
import { ThemeToggle } from "./theme";
import { UserProvider } from "./user-context";
import { Button } from "./ui/button";

const MAIN = [
  { href: "/dashboard", label: "Dashboard", icon: LayoutDashboard },
  { href: "/account", label: "Akun & 2FA", icon: UserCircle },
  { href: "/account/api", label: "API Key", icon: KeyRound },
];
const ADMIN = [
  { href: "/admin/servers", label: "Server", icon: Server },
  { href: "/admin/nodes", label: "Node", icon: HardDrive },
  { href: "/admin/locations", label: "Lokasi", icon: MapPin },
  { href: "/admin/eggs", label: "Egg", icon: Egg },
  { href: "/admin/users", label: "Pengguna", icon: Users },
  { href: "/admin/audit", label: "Log audit", icon: FileClock },
];

function NavItem({ href, label, icon: Icon, collapsed, active, onClick }: { href: string; label: string; icon: React.ElementType; collapsed: boolean; active: boolean; onClick?: () => void }) {
  return (
    <Link href={href} onClick={onClick} title={collapsed ? label : undefined} aria-label={collapsed ? label : undefined} aria-current={active ? "page" : undefined} className={cn("group relative flex items-center gap-3 rounded-xl px-3 py-2.5 text-sm font-medium transition-colors", active ? "text-fg" : "text-muted hover:text-fg hover:bg-fg/5")}>
      {active && <motion.span layoutId="nav-active" className="absolute inset-0 rounded-xl border border-neon-cyan/30 bg-gradient-to-r from-neon-cyan/15 to-neon-violet/15 shadow-glow" transition={{ type: "spring", damping: 28, stiffness: 340 }} />}
      <Icon className={cn("relative h-[18px] w-[18px] shrink-0", active && "text-neon-cyan")} aria-hidden />
      {!collapsed && <span className="relative truncate">{label}</span>}
    </Link>
  );
}

export function AppShell({ user, children }: { user: Me; children: React.ReactNode }) {
  const path = usePathname();
  const [collapsed, setCollapsed] = React.useState(false);
  const [mobile, setMobile] = React.useState(false);
  const [palette, setPalette] = React.useState(false);
  // item menu yang paling spesifik yang aktif (agar /account tidak ikut menyala di /account/api)
  const activeHref = [...MAIN, ...ADMIN].map((n) => n.href).filter((h) => path === h || path.startsWith(h + "/")).sort((a, b) => b.length - a.length)[0];

  React.useEffect(() => {
    try { setCollapsed(localStorage.getItem("kv-sidebar") === "1"); } catch { /* abaikan */ }
  }, []);
  React.useEffect(() => setMobile(false), [path]);
  const toggle = () => setCollapsed((c) => { try { localStorage.setItem("kv-sidebar", c ? "0" : "1"); } catch { /* abaikan */ } return !c; });

  // Menu bisa panjang: hanya area menu yang di-scroll (min-h-0 agar flex child boleh menyusut).
  const nav = (isCollapsed: boolean, onClick?: () => void) => (
    <nav className="flex min-h-0 flex-1 flex-col gap-1 overflow-y-auto overscroll-contain px-3 py-2" aria-label="Navigasi utama">
      {MAIN.map((n) => <NavItem key={n.href} {...n} collapsed={isCollapsed} active={activeHref === n.href} onClick={onClick} />)}
      {user.role === "ADMIN" && (
        <>
          <div className={cn("mt-4 flex items-center gap-2 px-3 pb-1 text-[11px] font-semibold uppercase tracking-widest text-muted/70", isCollapsed && "justify-center px-0")}>
            <ShieldCheck className="h-3.5 w-3.5" aria-hidden />
            {!isCollapsed && "Admin"}
          </div>
          {ADMIN.map((n) => <NavItem key={n.href} {...n} collapsed={isCollapsed} active={activeHref === n.href} onClick={onClick} />)}
        </>
      )}
    </nav>
  );

  const logout = async () => {
    await api("/api/auth/logout", { method: "POST" }).catch(() => undefined);
    location.href = "/login";
  };

  return (
    <UserProvider value={user}>
      {/* Satu layar penuh (100dvh). Hanya <main> yang di-scroll; sidebar dan topbar tetap di tempat. */}
      <div className="flex h-dvh overflow-hidden">
        {/* sidebar desktop */}
        <aside
          className={cn(
            "glass hidden h-dvh shrink-0 flex-col overflow-hidden border-y-0 border-l-0 bg-bg/95 transition-[width] duration-300 md:flex",
            collapsed ? "w-[76px]" : "w-64",
          )}
        >
          <div className={cn("flex h-16 shrink-0 items-center px-4", collapsed && "justify-center px-0")}><Logo collapsed={collapsed} /></div>
          {nav(collapsed)}
          <div className="shrink-0 border-t border-fg/10 p-3">
            <Button variant="ghost" size="sm" className="w-full justify-center" onClick={toggle} aria-label={collapsed ? "Perluas sidebar" : "Ciutkan sidebar"} aria-expanded={!collapsed}>
              {collapsed ? <ChevronsRight className="h-4 w-4" aria-hidden /> : <><ChevronsLeft className="h-4 w-4" aria-hidden /> Ciutkan</>}
            </Button>
          </div>
        </aside>

        {/* sidebar mobile (drawer) */}
        <AnimatePresence>
          {mobile && (
            <motion.div className="fixed inset-0 z-40 md:hidden" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
              <div className="absolute inset-0 bg-black/60" onClick={() => setMobile(false)} aria-hidden />
              <motion.aside
                initial={{ x: -288 }}
                animate={{ x: 0 }}
                exit={{ x: -288 }}
                transition={{ type: "spring", damping: 30, stiffness: 320 }}
                className="glass absolute inset-y-0 left-0 flex h-dvh w-72 flex-col overflow-hidden bg-bg/95"
                role="dialog"
                aria-modal="true"
                aria-label="Menu navigasi"
              >
                <div className="flex h-16 shrink-0 items-center justify-between px-4"><Logo /><Button variant="ghost" size="icon" onClick={() => setMobile(false)} aria-label="Tutup menu"><X className="h-4 w-4" aria-hidden /></Button></div>
                {nav(false, () => setMobile(false))}
              </motion.aside>
            </motion.div>
          )}
        </AnimatePresence>

        <div className="flex min-w-0 flex-1 flex-col">
          {/* topbar tetap di atas, background solid agar teks konten tidak tembus */}
          <header className="relative z-30 flex h-16 shrink-0 items-center gap-3 border-b border-fg/10 bg-bg/90 px-4 backdrop-blur-md sm:px-6">
            <Button variant="ghost" size="icon" className="md:hidden" onClick={() => setMobile(true)} aria-label="Buka menu"><Menu className="h-5 w-5" aria-hidden /></Button>
            <button onClick={() => setPalette(true)} className="glass flex h-10 min-w-0 flex-1 items-center gap-3 rounded-xl px-3 text-left text-sm text-muted transition-colors hover:border-neon-cyan/40 sm:max-w-sm" aria-label="Buka pencarian dan perintah">
              <Search className="h-4 w-4 shrink-0" aria-hidden />
              <span className="flex-1 truncate">Cari atau jalankan perintah…</span>
              <kbd className="hidden rounded border border-fg/15 px-1.5 py-0.5 text-[10px] sm:block">Ctrl K</kbd>
            </button>
            <div className="ml-auto flex shrink-0 items-center gap-2">
              <ThemeToggle />
              <div className="hidden items-center gap-2 pl-2 sm:flex">
                <div className="grid h-9 w-9 place-items-center rounded-full bg-gradient-to-br from-neon-cyan to-neon-violet text-sm font-bold text-white" aria-hidden>{user.username[0]?.toUpperCase()}</div>
                <div className="leading-tight"><div className="max-w-[10rem] truncate text-sm font-medium">{user.username}</div><div className="text-[11px] text-muted">{user.role === "ADMIN" ? "Administrator" : "Pelanggan"}</div></div>
              </div>
              <Button variant="ghost" size="icon" onClick={logout} aria-label="Keluar"><LogOut className="h-4 w-4" aria-hidden /></Button>
            </div>
          </header>

          <main id="konten" className="min-h-0 min-w-0 flex-1 overflow-y-auto overscroll-contain" style={{ scrollPaddingTop: 16 }}>
            <div className="mx-auto w-full max-w-7xl px-4 py-6 sm:px-6 lg:py-8">{children}</div>
            <footer className="flex items-center justify-center gap-1.5 pb-6 text-xs text-muted/70"><Globe2 className="h-3 w-3" aria-hidden /> kenverse v{APP_VERSION} · panel server game &amp; bot</footer>
          </main>
        </div>
      </div>
      <CommandPalette open={palette} setOpen={setPalette} />
    </UserProvider>
  );
}
