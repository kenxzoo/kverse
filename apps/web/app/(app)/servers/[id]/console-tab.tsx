"use client";
import { ChevronRight, Cpu, HardDrive, MemoryStick, Network, Wifi, WifiOff } from "lucide-react";
import * as React from "react";
import { Area, AreaChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { Card } from "@/components/ui/card";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";
import type { LiveStats, ServerDTO, Status } from "@/lib/types";
import { cn, formatBytes, formatMb } from "@/lib/utils";

const FG: Record<number, string> = {
  30: "#6b7280", 31: "#f87171", 32: "#e5e5e5", 33: "#facc15", 34: "#60a5fa", 35: "#e879f9", 36: "#00f0ff", 37: "#e5e7eb",
  90: "#9ca3af", 91: "#fca5a5", 92: "#f5f5f5", 93: "#fde68a", 94: "#93c5fd", 95: "#f0abfc", 96: "#9ef7ff", 97: "#ffffff",
};
interface Span { text: string; color?: string; bold?: boolean }

function parseAnsi(line: string): Span[] {
  const clean = line.replace(/\x1b\[[0-9;?]*[A-Za-ln-z]/g, "").replace(/\x1b\][^\x07]*\x07/g, "");
  const out: Span[] = [];
  let color: string | undefined;
  let bold = false;
  let last = 0;
  const re = /\x1b\[([0-9;]*)m/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(clean))) {
    if (m.index > last) out.push({ text: clean.slice(last, m.index), color, bold });
    for (const c of (m[1] || "0").split(";").map(Number)) {
      if (c === 0) { color = undefined; bold = false; }
      else if (c === 1) bold = true;
      else if (c === 22) bold = false;
      else if (c === 39) color = undefined;
      else if (FG[c]) color = FG[c];
    }
    last = re.lastIndex;
  }
  if (last < clean.length) out.push({ text: clean.slice(last), color, bold });
  return out;
}

const Line = React.memo(function Line({ text }: { text: string }) {
  return (
    <div className="whitespace-pre-wrap break-all leading-relaxed">
      {parseAnsi(text).map((s, i) => (
        <span key={i} style={{ color: s.color, fontWeight: s.bold ? 700 : undefined }}>{s.text}</span>
      ))}
    </div>
  );
});

interface Pt { t: string; cpu: number; mem: number }

export function ConsoleTab({ server, status, onStatus }: { server: ServerDTO; status: Status; onStatus: (s: Status) => void }) {
  const toast = useToast();
  const [lines, setLines] = React.useState<string[]>([]);
  const [conn, setConn] = React.useState<"connecting" | "open" | "closed">("connecting");
  const [stats, setStats] = React.useState<LiveStats | null>(server.stats);
  const [hist, setHist] = React.useState<Pt[]>([]);
  const [cmd, setCmd] = React.useState("");
  const past = React.useRef<string[]>([]);
  const pastIdx = React.useRef(-1);
  const box = React.useRef<HTMLDivElement>(null);
  const input = React.useRef<HTMLInputElement>(null);
  const stick = React.useRef(true);
  const onStatusRef = React.useRef(onStatus);
  onStatusRef.current = onStatus;
  const id = server.id;

  React.useEffect(() => {
    let ws: WebSocket | null = null;
    let closed = false;
    let retry = 0;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const buf: string[] = [];
    const flush = setInterval(() => {
      if (!buf.length) return;
      const add = buf.splice(0);
      setLines((l) => {
        const n = l.concat(add);
        return n.length > 1000 ? n.slice(-1000) : n;
      });
    }, 100);

    const schedule = () => {
      if (closed) return;
      retry++;
      timer = setTimeout(connect, Math.min(1000 * 2 ** retry, 15000));
    };
    const connect = async () => {
      setConn("connecting");
      try {
        const { token } = await api<{ token: string }>(`/api/servers/${id}/ws`, { method: "POST" });
        const proto = location.protocol === "https:" ? "wss" : "ws";
        ws = new WebSocket(`${proto}://${location.host}/ws/client?token=${encodeURIComponent(token)}`);
        ws.onopen = () => { retry = 0; setConn("open"); };
        ws.onmessage = (ev) => {
          let m: { t: string; d?: any; status?: Status | null };
          try { m = JSON.parse(ev.data as string); } catch { return; }
          if (m.t === "hello" && m.status) onStatusRef.current(m.status);
          else if (m.t === "history") setLines((m.d as string[]).slice(-1000));
          else if (m.t === "line") buf.push(m.d as string);
          else if (m.t === "status") onStatusRef.current(m.d as Status);
          else if (m.t === "stats") {
            const s = m.d as LiveStats;
            setStats(s);
            setHist((h) => [...h.slice(-59), { t: new Date().toLocaleTimeString("id-ID", { minute: "2-digit", second: "2-digit" }), cpu: Math.round(s.cpu * 10) / 10, mem: Math.round(s.memBytes / 1048576) }]);
          }
        };
        ws.onclose = () => { setConn("closed"); schedule(); };
        ws.onerror = () => ws?.close();
      } catch {
        setConn("closed");
        schedule();
      }
    };
    void connect();
    return () => {
      closed = true;
      clearTimeout(timer);
      clearInterval(flush);
      ws?.close();
    };
  }, [id]);

  React.useEffect(() => {
    const el = box.current;
    if (el && stick.current) el.scrollTop = el.scrollHeight;
  }, [lines]);

  const send = async (e: React.FormEvent) => {
    e.preventDefault();
    const text = cmd.trim();
    input.current?.focus();
    if (!text) return;
    past.current = [text, ...past.current].slice(0, 50);
    pastIdx.current = -1;
    setCmd("");
    try {
      await api(`/api/servers/${id}/command`, { method: "POST", body: { text } });
    } catch (err) {
      toast.error(err instanceof Error ? err.message : "Gagal mengirim perintah");
    }
    input.current?.focus();
  };
  const onKey = (e: React.KeyboardEvent) => {
    if (e.key === "ArrowUp") { e.preventDefault(); pastIdx.current = Math.min(pastIdx.current + 1, past.current.length - 1); setCmd(past.current[pastIdx.current] ?? ""); }
    if (e.key === "ArrowDown") { e.preventDefault(); pastIdx.current = Math.max(pastIdx.current - 1, -1); setCmd(pastIdx.current < 0 ? "" : past.current[pastIdx.current]); }
  };
  const focusInput = () => {
    if (!window.getSelection()?.toString()) input.current?.focus();
  };

  const live = status === "RUNNING" || status === "STARTING" || status === "STOPPING";
  const tiles = [
    { icon: Cpu, label: "CPU", value: live ? `${(stats?.cpu ?? 0).toFixed(1)}%` : "—", sub: server.limits.cpuPercent > 0 ? `batas ${server.limits.cpuPercent}%` : "tanpa batas" },
    { icon: MemoryStick, label: "RAM", value: live ? formatBytes(stats?.memBytes ?? 0) : "—", sub: server.limits.memoryMb > 0 ? `batas ${formatMb(server.limits.memoryMb)}` : "tanpa batas" },
    { icon: HardDrive, label: "Disk", value: formatBytes(stats?.diskBytes ?? 0), sub: server.limits.diskMb > 0 ? `batas ${formatMb(server.limits.diskMb)}` : "tanpa batas" },
    { icon: Network, label: "Jaringan", value: live ? `↓${formatBytes(stats?.netRx ?? 0)}` : "—", sub: live ? `↑${formatBytes(stats?.netTx ?? 0)}` : "tidak aktif" },
  ];
  const canType = status === "RUNNING" || status === "STARTING";

  return (
    <div className="space-y-4">
      <div className="grid grid-cols-2 gap-3 lg:grid-cols-4">
        {tiles.map((t) => (
          <Card key={t.label} className="min-w-0 p-3 sm:p-4">
            <div className="flex items-center justify-between text-[11px] uppercase tracking-wide text-muted sm:text-xs">{t.label}<t.icon className="h-4 w-4 text-neon-cyan" /></div>
            <div className="mt-2 truncate font-display text-lg font-bold tabular-nums sm:text-xl">{t.value}</div>
            <div className="truncate text-xs text-muted">{t.sub}</div>
          </Card>
        ))}
      </div>

      <Card className="overflow-hidden">
        <div className="flex items-center justify-between gap-3 border-b border-fg/10 px-4 py-2.5 text-xs">
          <div className="flex min-w-0 items-center gap-2"><span className="h-2.5 w-2.5 rounded-full bg-fg/30" /><span className="h-2.5 w-2.5 rounded-full bg-fg/30" /><span className="h-2.5 w-2.5 rounded-full bg-neon-cyan" /><span className="ml-2 truncate font-mono text-muted">{server.shortId}@kenverse</span></div>
          <span className={cn("flex shrink-0 items-center gap-1.5 whitespace-nowrap", conn === "open" ? "text-neon-cyan" : "text-amber-300")}>
            {conn === "open" ? <Wifi className="h-3.5 w-3.5" /> : <WifiOff className="h-3.5 w-3.5" />}
            {conn === "open" ? "Terhubung" : conn === "connecting" ? "Menghubungkan…" : "Terputus, mencoba lagi…"}
          </span>
        </div>
        <div
          ref={box}
          onClick={focusInput}
          onScroll={(e) => { const el = e.currentTarget; stick.current = el.scrollHeight - el.scrollTop - el.clientHeight < 40; }}
          className="terminal h-[60dvh] min-h-[340px] cursor-text overflow-y-auto p-3 text-[12.5px] text-slate-100 sm:p-4 sm:text-[13px] lg:h-[66vh]"
          role="log"
          aria-live="off"
          aria-label="Output console"
        >
          {lines.length === 0 && <div className="text-slate-500">{conn === "open" ? "Belum ada output. Jalankan server untuk melihat log." : "Menunggu koneksi…"}</div>}
          {lines.map((l, i) => <Line key={i} text={l} />)}
        </div>
        <form onSubmit={send} className="flex items-center gap-2 border-t border-fg/10 bg-black px-3 py-3 sm:px-4">
          <ChevronRight className="h-4 w-4 shrink-0 text-neon-cyan" aria-hidden />
          <input
            ref={input}
            value={cmd}
            onChange={(e) => setCmd(e.target.value)}
            onKeyDown={onKey}
            placeholder={canType ? "Ketik perintah lalu Enter…" : "Server belum berjalan"}
            className="terminal w-full min-w-0 bg-transparent text-[14px] text-neon-cyan outline-none placeholder:text-slate-600"
            aria-label="Perintah console"
            autoComplete="off"
            autoCapitalize="off"
            spellCheck={false}
          />
        </form>
      </Card>

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        {([["cpu", "CPU (%)", "#00f0ff"], ["mem", "RAM (MB)", "#ffffff"]] as const).map(([key, title, color]) => (
          <Card key={key} className="p-4">
            <div className="mb-2 text-sm font-medium">{title}</div>
            {hist.length < 2 ? (
              <div className="grid h-36 place-items-center text-center text-xs text-muted" role="status">Mengumpulkan data… grafik muncul setelah dua sampel.</div>
            ) : (
            <div className="h-36">
              <ResponsiveContainer width="100%" height="100%">
                <AreaChart data={hist} margin={{ left: -18, right: 6, top: 4 }}>
                  <defs><linearGradient id={`g-${key}`} x1="0" y1="0" x2="0" y2="1"><stop offset="0" stopColor={color} stopOpacity={0.4} /><stop offset="1" stopColor={color} stopOpacity={0} /></linearGradient></defs>
                  <CartesianGrid stroke="rgb(128 128 128 / 0.15)" vertical={false} />
                  <XAxis dataKey="t" hide />
                  <YAxis tick={{ fill: "#8c8c8c", fontSize: 10 }} tickLine={false} axisLine={false} domain={[0, key === "mem" && server.limits.memoryMb > 0 ? server.limits.memoryMb : "auto"]} />
                  <Tooltip contentStyle={{ background: "#000", border: "1px solid rgb(255 255 255 / 0.15)", borderRadius: 12, color: "#f5f5f5" }} />
                  <Area type="monotone" dataKey={key} stroke={color} strokeWidth={2} fill={`url(#g-${key})`} isAnimationActive={false} />
                </AreaChart>
              </ResponsiveContainer>
            </div>
            )}
          </Card>
        ))}
      </div>
    </div>
  );
}
