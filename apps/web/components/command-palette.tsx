"use client";
import { AnimatePresence, motion } from "framer-motion";
import { CornerDownLeft, LayoutDashboard, LogOut, Moon, Search, Server, Shield, UserCircle } from "lucide-react";
import { useRouter } from "next/navigation";
import * as React from "react";
import { api } from "@/lib/client";
import type { ServerDTO } from "@/lib/types";
import { cn } from "@/lib/utils";
import { useTheme } from "./theme";
import { useUser } from "./user-context";

interface Cmd {
  id: string;
  label: string;
  hint?: string;
  icon: React.ReactNode;
  run: () => void;
}

export function CommandPalette({ open, setOpen }: { open: boolean; setOpen: (v: boolean) => void }) {
  const router = useRouter();
  const user = useUser();
  const { toggle } = useTheme();
  const [q, setQ] = React.useState("");
  const [idx, setIdx] = React.useState(0);
  const [servers, setServers] = React.useState<ServerDTO[]>([]);
  const inputRef = React.useRef<HTMLInputElement>(null);

  React.useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") {
        e.preventDefault();
        setOpen(!open);
      }
      if (e.key === "Escape") setOpen(false);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [open, setOpen]);

  React.useEffect(() => {
    if (!open) return;
    setQ("");
    setIdx(0);
    setTimeout(() => inputRef.current?.focus(), 30);
    api<{ servers: ServerDTO[] }>("/api/servers").then((d) => setServers(d.servers)).catch(() => undefined);
  }, [open]);

  const go = (href: string) => () => {
    setOpen(false);
    router.push(href);
  };
  const cmds: Cmd[] = [
    { id: "dash", label: "Dashboard", icon: <LayoutDashboard className="h-4 w-4" />, run: go("/dashboard") },
    { id: "acc", label: "Akun & keamanan (2FA)", icon: <UserCircle className="h-4 w-4" />, run: go("/account") },
    ...(user.role === "ADMIN"
      ? [
          { id: "a-nodes", label: "Admin: Node", icon: <Shield className="h-4 w-4" />, run: go("/admin/nodes") },
          { id: "a-servers", label: "Admin: Server", icon: <Shield className="h-4 w-4" />, run: go("/admin/servers") },
          { id: "a-eggs", label: "Admin: Egg", icon: <Shield className="h-4 w-4" />, run: go("/admin/eggs") },
          { id: "a-users", label: "Admin: Pengguna", icon: <Shield className="h-4 w-4" />, run: go("/admin/users") },
          { id: "a-loc", label: "Admin: Lokasi", icon: <Shield className="h-4 w-4" />, run: go("/admin/locations") },
          { id: "a-audit", label: "Admin: Log audit", icon: <Shield className="h-4 w-4" />, run: go("/admin/audit") },
        ]
      : []),
    ...servers.map((s) => ({ id: `s-${s.id}`, label: s.name, hint: s.egg.name, icon: <Server className="h-4 w-4" />, run: go(`/servers/${s.id}`) })),
    { id: "theme", label: "Ganti tema terang/gelap", icon: <Moon className="h-4 w-4" />, run: () => { toggle(); setOpen(false); } },
    {
      id: "logout",
      label: "Keluar",
      icon: <LogOut className="h-4 w-4" />,
      run: async () => {
        await api("/api/auth/logout", { method: "POST" }).catch(() => undefined);
        location.href = "/login";
      },
    },
  ];
  const list = cmds.filter((c) => (c.label + " " + (c.hint ?? "")).toLowerCase().includes(q.toLowerCase()));

  const onKeyDown = (e: React.KeyboardEvent) => {
    if (e.key === "ArrowDown") { e.preventDefault(); setIdx((i) => Math.min(i + 1, list.length - 1)); }
    if (e.key === "ArrowUp") { e.preventDefault(); setIdx((i) => Math.max(i - 1, 0)); }
    if (e.key === "Enter") { e.preventDefault(); list[idx]?.run(); }
  };

  return (
    <AnimatePresence>
      {open && (
        <motion.div className="fixed inset-0 z-[70] flex items-start justify-center px-4 pt-[14vh]" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }}>
          <div className="absolute inset-0 bg-black/60 backdrop-blur-sm" onClick={() => setOpen(false)} aria-hidden />
          <motion.div role="dialog" aria-modal="true" aria-label="Command palette" initial={{ y: -20, scale: 0.97 }} animate={{ y: 0, scale: 1 }} exit={{ y: -10, opacity: 0 }} className="glass relative w-full max-w-xl overflow-hidden rounded-2xl bg-bg/90">
            <div className="flex items-center gap-3 border-b border-fg/10 px-4">
              <Search className="h-4 w-4 text-muted" />
              <input ref={inputRef} value={q} onChange={(e) => { setQ(e.target.value); setIdx(0); }} onKeyDown={onKeyDown} placeholder="Cari halaman, server, atau aksi…" className="h-14 w-full bg-transparent text-sm outline-none placeholder:text-muted" aria-label="Cari perintah" />
              <kbd className="rounded border border-fg/15 px-1.5 py-0.5 text-[10px] text-muted">ESC</kbd>
            </div>
            <ul className="max-h-[52vh] overflow-y-auto p-2" role="listbox">
              {list.length === 0 && <li className="px-3 py-6 text-center text-sm text-muted">Tidak ada hasil</li>}
              {list.map((c, i) => (
                <li key={c.id} role="option" aria-selected={i === idx}>
                  <button onMouseEnter={() => setIdx(i)} onClick={c.run} className={cn("flex w-full items-center gap-3 rounded-xl px-3 py-2.5 text-left text-sm transition-colors", i === idx ? "bg-neon-violet/20 text-fg" : "text-fg/80")}>
                    <span className="text-neon-cyan">{c.icon}</span>
                    <span className="flex-1">{c.label}</span>
                    {c.hint && <span className="text-xs text-muted">{c.hint}</span>}
                    {i === idx && <CornerDownLeft className="h-3.5 w-3.5 text-muted" />}
                  </button>
                </li>
              ))}
            </ul>
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}
