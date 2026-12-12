import { cn } from "@/lib/utils";
import type { Status } from "@/lib/types";

const MAP: Record<Status, { label: string; cls: string; pulse?: boolean }> = {
  RUNNING: { label: "Berjalan", cls: "text-emerald-400 bg-emerald-400/10 border-emerald-400/30", pulse: true },
  OFFLINE: { label: "Mati", cls: "text-slate-400 bg-slate-400/10 border-slate-400/25" },
  STARTING: { label: "Memulai", cls: "text-amber-400 bg-amber-400/10 border-amber-400/30", pulse: true },
  STOPPING: { label: "Menghentikan", cls: "text-amber-400 bg-amber-400/10 border-amber-400/30", pulse: true },
  INSTALLING: { label: "Menginstal", cls: "text-neon-cyan bg-neon-cyan/10 border-neon-cyan/30", pulse: true },
  INSTALL_FAILED: { label: "Instal gagal", cls: "text-red-400 bg-red-400/10 border-red-400/30" },
  ERROR: { label: "Error", cls: "text-red-400 bg-red-400/10 border-red-400/30" },
};

export function StatusBadge({ status, className }: { status: Status; className?: string }) {
  const m = MAP[status] ?? MAP.OFFLINE;
  return (
    <span className={cn("inline-flex items-center gap-1.5 rounded-full border px-2.5 py-0.5 text-xs font-medium", m.cls, className)}>
      <span className={cn("h-1.5 w-1.5 rounded-full bg-current", m.pulse && "animate-pulse")} aria-hidden />
      {m.label}
    </span>
  );
}

export function Pill({ children, tone = "muted", className }: { children: React.ReactNode; tone?: "muted" | "ok" | "warn" | "bad" | "info"; className?: string }) {
  const t = {
    muted: "text-muted bg-fg/5 border-fg/10",
    ok: "text-emerald-400 bg-emerald-400/10 border-emerald-400/30",
    warn: "text-amber-400 bg-amber-400/10 border-amber-400/30",
    bad: "text-red-400 bg-red-400/10 border-red-400/30",
    info: "text-neon-cyan bg-neon-cyan/10 border-neon-cyan/30",
  }[tone];
  return <span className={cn("inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-xs", t, className)}>{children}</span>;
}
