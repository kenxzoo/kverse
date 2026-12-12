"use client";
import { motion } from "framer-motion";
import { Activity, Cpu, HardDrive, MemoryStick, Plus, Server as ServerIcon, ServerOff } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { Area, AreaChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { useUser } from "@/components/user-context";
import { PageHeader } from "@/components/page-header";
import { PowerButtons } from "@/components/power-buttons";
import { TiltCard } from "@/components/tilt-card";
import { Button } from "@/components/ui/button";
import { Card, EmptyState, MotionCard, Skeleton } from "@/components/ui/card";
import { Counter } from "@/components/ui/counter";
import { StatusBadge } from "@/components/ui/status-badge";
import { CopyButton } from "@/components/copy-button";
import { useApi } from "@/lib/client";
import type { ServerDTO } from "@/lib/types";
import { formatBytes, formatMb } from "@/lib/utils";

// Server dianggap punya data live bila sedang aktif; server mati menampilkan "—", bukan angka sisa.
const isLive = (s: ServerDTO) => s.status === "RUNNING" || s.status === "STARTING" || s.status === "STOPPING";

interface Overview { nodes: number; nodesOnline: number; users: number }

function Bar({ value, tone }: { value: number; tone: string }) {
  return (
    <div className="h-1.5 overflow-hidden rounded-full bg-fg/10">
      <motion.div className={`h-full rounded-full ${tone}`} initial={{ width: 0 }} animate={{ width: `${Math.min(100, Math.max(0, value))}%` }} transition={{ duration: 0.6 }} />
    </div>
  );
}

export function Dashboard() {
  const user = useUser();
  const isAdmin = user.role === "ADMIN";
  const [scope, setScope] = React.useState<"mine" | "all">("mine");
  React.useEffect(() => {
    try {
      if (localStorage.getItem("kenverse.dashScope") === "all") setScope("all");
    } catch {
      /* penyimpanan diblokir: pakai default */
    }
  }, []);
  const pickScope = (v: "mine" | "all") => {
    setScope(v);
    try {
      localStorage.setItem("kenverse.dashScope", v);
    } catch {
      /* penyimpanan diblokir: pilihan hanya berlaku sesi ini */
    }
  };
  const effScope = isAdmin ? scope : "mine";
  const { data, loading, error, reload } = useApi<{ servers: ServerDTO[] }>(`/api/servers?scope=${effScope}`, 5000);
  const ov = useApi<Overview>(user.role === "ADMIN" ? "/api/admin/overview" : null, 15000);
  const servers = data?.servers ?? [];

  const running = servers.filter((s) => s.status === "RUNNING").length;
  const cpu = servers.reduce((a, s) => a + (s.stats?.cpu ?? 0), 0);
  const mem = servers.reduce((a, s) => a + (s.stats?.memBytes ?? 0), 0);
  const memLimit = servers.reduce((a, s) => a + s.limits.memoryMb, 0);

  // riwayat live untuk grafik (sampel tiap refresh)
  const [hist, setHist] = React.useState<{ t: string; cpu: number; mem: number }[]>([]);
  React.useEffect(() => {
    if (!data) return;
    const t = new Date().toLocaleTimeString("id-ID", { hour: "2-digit", minute: "2-digit", second: "2-digit" });
    setHist((h) => [...h.slice(-39), { t, cpu: Math.round(cpu * 10) / 10, mem: Math.round(mem / 1048576) }]);
  }, [data]); // eslint-disable-line react-hooks/exhaustive-deps

  const stats = [
    { label: "Total server", value: servers.length, icon: ServerIcon, tone: "text-neon-cyan" },
    { label: "Sedang berjalan", value: running, icon: Activity, tone: "text-emerald-400" },
    { label: "CPU terpakai", value: cpu, decimals: 1, suffix: "%", icon: Cpu, tone: "text-neon-violet" },
    { label: "RAM terpakai", text: formatBytes(mem), icon: MemoryStick, tone: "text-neon-pink" },
  ];

  return (
    <>
      <PageHeader
        title={`Halo, ${user.username} 👋`}
        subtitle={user.role === "ADMIN" && ov.data ? `${ov.data.nodesOnline}/${ov.data.nodes} node online · ${ov.data.users} pengguna` : "Ringkasan server kamu"}
        actions={user.role === "ADMIN" && <Link href="/admin/servers"><Button variant="primary"><Plus className="h-4 w-4" />Server baru</Button></Link>}
      />

      <div className="grid grid-cols-2 gap-3 sm:gap-4 lg:grid-cols-4">
        {stats.map((s, i) => (
          <MotionCard key={s.label} delay={i * 0.07} hover className="p-4 sm:p-5">
            <div className="flex items-center justify-between text-muted"><span className="text-xs font-medium uppercase tracking-wide">{s.label}</span><s.icon className={`h-4 w-4 ${s.tone}`} /></div>
            <div className="mt-3 font-display text-2xl font-bold sm:text-3xl">{loading ? <Skeleton className="h-8 w-16" /> : "text" in s ? s.text : <Counter value={s.value} decimals={s.decimals} suffix={s.suffix} />}</div>
          </MotionCard>
        ))}
      </div>

      <MotionCard delay={0.3} className="mt-4 p-4 sm:mt-6 sm:p-5">
        <div className="mb-3 flex items-center justify-between">
          <h2 className="font-display text-lg font-semibold">Aktivitas resource (live)</h2>
          <span className="flex items-center gap-1.5 text-xs text-muted"><span className="h-2 w-2 animate-pulse rounded-full bg-emerald-400" />diperbarui tiap 5 detik</span>
        </div>
        {hist.length < 2 ? (
          <div className="grid h-52 place-items-center px-6 text-center text-sm text-muted sm:h-64" role="status">Mengumpulkan data… grafik muncul setelah dua sampel (±5 detik).</div>
        ) : (
        <div className="h-52 sm:h-64">
          <ResponsiveContainer width="100%" height="100%">
            <AreaChart data={hist} margin={{ left: -12, right: 8, top: 8 }}>
              <defs>
                <linearGradient id="gcpu" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="#22d3ee" stopOpacity={0.5} /><stop offset="1" stopColor="#22d3ee" stopOpacity={0} /></linearGradient>
                <linearGradient id="gmem" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor="#ec4899" stopOpacity={0.45} /><stop offset="1" stopColor="#ec4899" stopOpacity={0} /></linearGradient>
              </defs>
              <CartesianGrid stroke="rgb(148 163 184 / 0.15)" vertical={false} />
              <XAxis dataKey="t" tick={{ fill: "#94a3b8", fontSize: 11 }} tickLine={false} axisLine={false} minTickGap={40} />
              <YAxis yAxisId="l" tick={{ fill: "#94a3b8", fontSize: 11 }} tickLine={false} axisLine={false} unit="%" />
              <YAxis yAxisId="r" orientation="right" tick={{ fill: "#94a3b8", fontSize: 11 }} tickLine={false} axisLine={false} unit="M" />
              <Tooltip contentStyle={{ background: "rgb(8 10 18 / 0.92)", border: "1px solid rgb(255 255 255 / 0.12)", borderRadius: 12, color: "#e2e8f0" }} />
              <Area yAxisId="l" type="monotone" dataKey="cpu" name="CPU %" stroke="#22d3ee" strokeWidth={2} fill="url(#gcpu)" isAnimationActive={false} />
              <Area yAxisId="r" type="monotone" dataKey="mem" name="RAM MB" stroke="#ec4899" strokeWidth={2} fill="url(#gmem)" isAnimationActive={false} />
            </AreaChart>
          </ResponsiveContainer>
        </div>
        )}
      </MotionCard>

      <div className="mb-3 mt-8 flex flex-wrap items-center justify-between gap-3">
        <div className="flex flex-wrap items-center gap-3">
          <h2 className="font-display text-xl font-semibold">{effScope === "all" ? "Semua server" : "Server kamu"}</h2>
          {isAdmin && (
            <div role="group" aria-label="Tampilkan server" className="inline-flex rounded-xl border border-fg/15 bg-fg/[0.03] p-1 text-xs">
              {([["mine", "Server saya"], ["all", "Semua pengguna"]] as const).map(([v, label]) => (
                <button key={v} type="button" aria-pressed={effScope === v} onClick={() => pickScope(v)} className={`rounded-lg px-3 py-1.5 font-medium transition-colors ${effScope === v ? "bg-neon-cyan text-[#041014]" : "text-muted hover:text-fg"}`}>{label}</button>
              ))}
            </div>
          )}
        </div>
        <span className="text-sm text-muted">{formatMb(memLimit)} RAM dialokasikan</span>
      </div>
      {error && <Card className="mb-4 border-red-500/30 p-4 text-sm text-red-400">{error} <Button size="sm" variant="ghost" onClick={() => void reload()}>Coba lagi</Button></Card>}
      {loading ? (
        <div className="grid grid-cols-1 gap-4 md:grid-cols-2 xl:grid-cols-3">{[0, 1, 2].map((i) => <Skeleton key={i} className="h-44" />)}</div>
      ) : servers.length === 0 ? (
        <EmptyState icon={<ServerOff className="mx-auto h-10 w-10" />} title="Belum ada server" hint={user.role === "ADMIN" ? "Tambahkan node, lalu buat server pertama dari menu Admin → Server." : "Hubungi admin untuk dibuatkan server."} />
      ) : (
        <div className="grid grid-cols-1 gap-4 md:grid-cols-2 xl:grid-cols-3">
          {servers.map((s, i) => (
            <motion.div key={s.id} className="h-full" initial={{ opacity: 0, y: 16 }} animate={{ opacity: 1, y: 0 }} transition={{ delay: i * 0.05 }}>
              <TiltCard className="h-full"><Card hover className="flex h-full flex-col gap-4 p-5">
                <div className="flex items-start justify-between gap-3">
                  <Link href={`/servers/${s.id}`} className="min-w-0 flex-1">
                    <div className="truncate font-display text-lg font-semibold hover:text-neon-cyan">{s.name}</div>
                    <div className="truncate text-xs text-muted">{s.egg.name} · Node: {s.node.name}</div>
                  </Link>
                  <div className="flex flex-col items-end gap-1"><StatusBadge status={s.status} />{s.suspended && <span className="rounded-full border border-red-400/30 bg-red-400/10 px-2 py-0.5 text-[10px] text-red-400">Ditangguhkan</span>}</div>
                </div>
                <div className="flex items-center justify-between gap-2 rounded-xl bg-fg/5 px-3 py-2 font-mono text-xs">
                  <span className="truncate">{s.address ? `${s.address.host}:${s.address.port}` : "—"}</span>
                  {s.address && <CopyButton text={`${s.address.host}:${s.address.port}`} />}
                </div>
                <div className="space-y-2.5 text-xs">
                  <div><div className="mb-1 flex justify-between text-muted"><span>CPU</span><span>{isLive(s) ? `${(s.stats?.cpu ?? 0).toFixed(1)}% / ${s.limits.cpuPercent > 0 ? `${s.limits.cpuPercent}%` : "tanpa batas"}` : "—"}</span></div><Bar value={isLive(s) && s.limits.cpuPercent > 0 ? ((s.stats?.cpu ?? 0) / s.limits.cpuPercent) * 100 : 0} tone="bg-neon-cyan" /></div>
                  <div><div className="mb-1 flex justify-between text-muted"><span>RAM</span><span>{isLive(s) ? `${formatBytes(s.stats?.memBytes ?? 0)} / ${s.limits.memoryMb > 0 ? formatMb(s.limits.memoryMb) : "tanpa batas"}` : "—"}</span></div><Bar value={isLive(s) && s.limits.memoryMb > 0 ? ((s.stats?.memBytes ?? 0) / (s.limits.memoryMb * 1048576)) * 100 : 0} tone="bg-neon-pink" /></div>
                </div>
                <div className="mt-auto flex items-center justify-between pt-1">
                  <PowerButtons serverId={s.id} status={s.status} suspended={s.suspended} compact onDone={() => setTimeout(() => void reload(), 1200)} />
                  {!s.node.online && <span className="flex items-center gap-1 text-xs text-amber-400"><HardDrive className="h-3 w-3" />node offline</span>}
                </div>
              </Card></TiltCard>
            </motion.div>
          ))}
        </div>
      )}
    </>
  );
}
