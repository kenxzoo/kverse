"use client";
import {
  Archive, ArrowUp, CheckSquare, ChevronDown, ChevronRight, File as FileIcon, FilePlus, Folder, FolderInput,
  FolderOpen, FolderPlus, Home, Image as ImageIcon, Pencil, RefreshCw, Save, Square, Trash2, Upload, X,
} from "lucide-react";
import dynamic from "next/dynamic";
import * as React from "react";
import { useTheme } from "@/components/theme";
import { Button } from "@/components/ui/button";
import { Card, Skeleton } from "@/components/ui/card";
import { Field, Input } from "@/components/ui/form";
import { Confirm, Modal } from "@/components/ui/modal";
import { useToast } from "@/components/ui/toast";
import { api } from "@/lib/client";
import { cn, formatBytes } from "@/lib/utils";

const Editor = dynamic(() => import("@monaco-editor/react"), { ssr: false, loading: () => <Skeleton className="h-[420px]" /> });

interface Entry { name: string; isDir: boolean; size: number; mtime: number; mode: string; symlink: boolean }
type Kind = "newfile" | "newdir" | "rename" | "archive" | "move" | "extract";
interface ModalState { kind: Kind; target?: string }
interface JobStatus { jobId: string; state: "running" | "done" | "failed" | "canceled"; files: number; dirs: number; skipped: number; bytes: number; message?: string }

const PREVIEW_MAX = 2 * 1024 * 1024; // batas pratinjau/edit di browser (sama dengan daemon)

const join = (dir: string, name: string) => (dir === "/" ? "" : dir) + "/" + name;
const parentOf = (p: string) => p.split("/").slice(0, -1).join("/") || "/";
const baseName = (p: string) => p.split("/").pop() ?? p;
const extOf = (n: string) => n.split(".").pop()?.toLowerCase() ?? "";
const isArchive = (n: string) => /\.(zip|tar|tgz|tar\.gz)$/i.test(n);
const stemOf = (n: string) => n.replace(/\.(tar\.gz|tgz|tar|zip)$/i, "");
const todayStamp = () => new Date().toISOString().slice(0, 10);
const IMG: Record<string, string> = { png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", gif: "image/gif", webp: "image/webp", bmp: "image/bmp" };
const LANG: Record<string, string> = {
  js: "javascript", mjs: "javascript", cjs: "javascript", ts: "typescript", json: "json", yml: "yaml", yaml: "yaml", md: "markdown",
  sh: "shell", py: "python", java: "java", xml: "xml", html: "html", css: "css", properties: "ini", ini: "ini", toml: "ini", txt: "plaintext", log: "plaintext",
};
const langOf = (n: string) => LANG[extOf(n)] ?? "plaintext";
const TITLE: Record<Kind, string> = {
  newfile: "File baru", newdir: "Folder baru", rename: "Ubah nama", archive: "Kompres ke arsip", move: "Pindah ke folder", extract: "Ekstrak arsip",
};

function TreeNode({ serverId, path, name, depth, cwd, onSelect, reloadKey }: { serverId: string; path: string; name: string; depth: number; cwd: string; onSelect: (p: string) => void; reloadKey: number }) {
  const [open, setOpen] = React.useState(path === "/");
  const [kids, setKids] = React.useState<Entry[] | null>(null);
  React.useEffect(() => {
    if (!open) return;
    api<{ entries: Entry[] }>(`/api/servers/${serverId}/files?path=${encodeURIComponent(path)}`)
      .then((d) => setKids(d.entries.filter((e) => e.isDir)))
      .catch(() => setKids([]));
  }, [open, path, serverId, reloadKey]);
  return (
    <div>
      <button
        onClick={() => { onSelect(path); setOpen((o) => !o || cwd !== path); }}
        className={cn("flex w-full items-center gap-1.5 rounded-lg px-2 py-1.5 text-left text-sm transition-colors hover:bg-fg/5", cwd === path && "bg-neon-cyan/15")}
        style={{ paddingLeft: 8 + depth * 12 }}
      >
        {open ? <ChevronDown className="h-3.5 w-3.5 shrink-0 text-muted" aria-hidden /> : <ChevronRight className="h-3.5 w-3.5 shrink-0 text-muted" aria-hidden />}
        <Folder className="h-4 w-4 shrink-0 text-neon-cyan" aria-hidden />
        <span className="truncate">{name}</span>
      </button>
      {open && kids?.map((k) => <TreeNode key={k.name} serverId={serverId} path={join(path, k.name)} name={k.name} depth={depth + 1} cwd={cwd} onSelect={onSelect} reloadKey={reloadKey} />)}
    </div>
  );
}

export function FilesTab({ serverId }: { serverId: string }) {
  const toast = useToast();
  const { dark } = useTheme();
  const [cwd, setCwd] = React.useState("/");
  const [entries, setEntries] = React.useState<Entry[] | null>(null);
  const [err, setErr] = React.useState<string | null>(null);
  const [reloadKey, setReloadKey] = React.useState(0);
  const [file, setFile] = React.useState<{ path: string; content: string; original: string } | null>(null);
  const [image, setImage] = React.useState<{ path: string; src: string } | null>(null);
  const [saving, setSaving] = React.useState(false);
  const [sel, setSel] = React.useState<Set<string>>(() => new Set());
  const [modal, setModal] = React.useState<ModalState | null>(null);
  const [nameVal, setNameVal] = React.useState("");
  const [busy, setBusy] = React.useState(false);
  const [del, setDel] = React.useState<string[] | null>(null);
  const [progress, setProgress] = React.useState<string | null>(null);
  const [job, setJob] = React.useState<{ id: string; name: string } | null>(null);
  const [jobStatus, setJobStatus] = React.useState<JobStatus | null>(null);
  const [cancelling, setCancelling] = React.useState(false);
  const fileInput = React.useRef<HTMLInputElement>(null);
  const saveRef = React.useRef<() => void>(() => {});
  const openingRef = React.useRef(false); // cegah klik ganda membuka file/dialog berulang

  const dirty = !!file && file.content !== file.original;
  const names = (entries ?? []).map((e) => e.name);
  const allSel = names.length > 0 && names.every((n) => sel.has(n));
  const selPaths = [...sel].map((n) => join(cwd, n));
  const crumbs = cwd.split("/").filter(Boolean);

  const load = React.useCallback(async (p: string) => {
    setEntries(null);
    setErr(null);
    try {
      const d = await api<{ entries: Entry[] }>(`/api/servers/${serverId}/files?path=${encodeURIComponent(p)}`);
      setEntries(d.entries);
    } catch (e) {
      setErr(e instanceof Error ? e.message : "Gagal memuat");
      setEntries([]);
    }
  }, [serverId]);

  React.useEffect(() => { void load(cwd); }, [cwd, load, reloadKey]);
  React.useEffect(() => { setSel(new Set()); }, [cwd]);

  const refresh = () => setReloadKey((k) => k + 1);

  // Polling status job ekstrak sampai selesai, gagal, atau dibatalkan.
  const jobId = job?.id;
  React.useEffect(() => {
    if (!jobId) return;
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const tick = async () => {
      try {
        const st = await api<JobStatus>(`/api/servers/${serverId}/files/jobs/${jobId}`);
        if (cancelled) return;
        if (st.state === "running") {
          setJobStatus(st);
          timer = setTimeout(tick, 800);
          return;
        }
        setJob(null);
        setJobStatus(null);
        setCancelling(false);
        setReloadKey((k) => k + 1);
        if (st.state === "done") {
          toast.success(`Diekstrak ${st.files} file${st.skipped ? `, ${st.skipped} dilewati (symlink atau tidak aman)` : ""}`);
        } else if (st.state === "canceled") {
          toast.info("Ekstraksi dibatalkan. File yang sudah terekstrak tetap ada.");
        } else {
          toast.error(st.message ?? "Ekstraksi gagal");
        }
      } catch (x) {
        if (cancelled) return;
        setJob(null);
        setJobStatus(null);
        setCancelling(false);
        toast.error(x instanceof Error ? x.message : "Gagal memeriksa status ekstraksi");
      }
    };
    timer = setTimeout(tick, 300);
    return () => {
      cancelled = true;
      if (timer) clearTimeout(timer);
    };
    // toast stabil dari provider; hanya id job yang memicu polling ulang
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [jobId, serverId]);

  const cancelJob = async () => {
    if (!job) return;
    setCancelling(true);
    try {
      await api(`/api/servers/${serverId}/files/jobs/${job.id}`, { method: "DELETE" });
    } catch (x) {
      setCancelling(false);
      toast.error(x instanceof Error ? x.message : "Gagal membatalkan");
    }
  };

  // Pindah folder / buka file lain: tanya dulu bila editor punya perubahan belum disimpan
  const go = (p: string) => {
    if (dirty && !confirm("Perubahan belum disimpan. Tutup editor?")) return;
    setFile(null);
    setImage(null);
    setCwd(p);
  };
  const up = () => { if (cwd !== "/") go(parentOf(cwd)); };

  const openEntry = async (e: Entry) => {
    const path = join(cwd, e.name);
    if (e.isDir) return go(path);
    if (openingRef.current) return;
    if (isArchive(e.name)) return openModal("extract", path, extractDefault(cwd, e.name));
    if (dirty && !confirm("Perubahan belum disimpan. Buka file lain?")) return;
    if (e.size > PREVIEW_MAX) {
      toast.info("File terlalu besar untuk dibuka di browser (maks 2 MB).");
      return;
    }
    openingRef.current = true;
    try {
      const d = await api<{ binary: boolean; content: string; data?: string }>(`/api/servers/${serverId}/files/content?path=${encodeURIComponent(path)}`);
      if (d.binary) {
        const mime = IMG[extOf(e.name)];
        if (mime && d.data) {
          setFile(null);
          setImage({ path, src: `data:${mime};base64,${d.data}` });
          return;
        }
        toast.info("File biner tidak bisa dilihat di browser.");
        return;
      }
      setImage(null);
      setFile({ path, content: d.content, original: d.content });
    } catch (x) {
      toast.error(x instanceof Error ? x.message : "Gagal membuka file");
    } finally {
      openingRef.current = false;
    }
  };

  const save = async () => {
    if (!file) return;
    setSaving(true);
    try {
      await api(`/api/servers/${serverId}/files/content`, { method: "PUT", body: { path: file.path, content: file.content } });
      setFile({ ...file, original: file.content });
      toast.success("File disimpan");
    } catch (x) {
      toast.error(x instanceof Error ? x.message : "Gagal menyimpan");
    } finally {
      setSaving(false);
    }
  };
  saveRef.current = () => void save();

  const fileOp = <T = unknown,>(body: object) => api<T>(`/api/servers/${serverId}/files/op`, { method: "POST", body });

  const runEach = async (paths: string[], make: (p: string) => object) => {
    let fail = 0;
    for (const p of paths) {
      try { await fileOp(make(p)); } catch { fail++; }
    }
    return fail;
  };
  const finish = (fail: number, okMsg: string) => {
    if (fail) toast.error(`${fail} item gagal diproses`);
    else toast.success(okMsg);
    setSel(new Set());
    refresh();
  };

  const openModal = (kind: Kind, target?: string, initial = "") => {
    setNameVal(initial);
    setModal({ kind, target });
  };

  const submit = async () => {
    if (!modal || busy) return;
    const v = nameVal.trim();
    setBusy(true);
    try {
      if (modal.kind === "archive") {
        if (!v || /[\\/]/.test(v)) return toast.error("Nama arsip tidak valid");
        const to = join(cwd, /\.(zip|tar\.gz)$/i.test(v) ? v : `${v}.zip`);
        await fileOp({ op: "archive", paths: selPaths, to });
        toast.success("Arsip dibuat");
        setSel(new Set());
        refresh();
      } else if (modal.kind === "extract") {
        if (!modal.target) return;
        const dir = v.replace(/^\/+|\/+$/g, "");
        if (/\\/.test(dir) || dir.split("/").includes("..")) return toast.error("Folder tujuan tidak valid");
        // Folder tujuan dihitung dari root; kosong berarti root (/).
        const to = "/" + dir;
        const r = await fileOp<{ jobId: string }>({ op: "extract", path: modal.target, to });
        setJob({ id: r.jobId, name: baseName(modal.target) });
        setSel(new Set());
      } else if (modal.kind === "move") {
        const dest = "/" + v.replace(/^\/+|\/+$/g, "");
        if (dest.split("/").includes("..")) return toast.error("Path tujuan tidak valid");
        if (dest !== "/") {
          try { await fileOp({ op: "mkdir", path: dest }); } catch { /* sudah ada */ }
        }
        const fail = await runEach(selPaths, (p) => ({ op: "rename", path: p, to: join(dest, baseName(p)) }));
        finish(fail, "Dipindahkan");
      } else {
        if (!v || v.includes("/") || v === "." || v === "..") return toast.error("Nama tidak valid");
        if (modal.kind === "newdir") await fileOp({ op: "mkdir", path: join(cwd, v) });
        else if (modal.kind === "newfile") await api(`/api/servers/${serverId}/files/content`, { method: "PUT", body: { path: join(cwd, v), content: "" } });
        else if (modal.target) await fileOp({ op: "rename", path: modal.target, to: join(cwd, v) });
        toast.success("Berhasil");
        refresh();
      }
      setModal(null);
    } catch (x) {
      toast.error(x instanceof Error ? x.message : "Gagal");
    } finally {
      setBusy(false);
    }
  };

  const doDelete = async () => {
    if (!del) return;
    const fail = await runEach(del, (p) => ({ op: "delete", path: p }));
    finish(fail, "Dihapus");
  };

  const toggle = (n: string) => {
    setSel((s) => {
      const x = new Set(s);
      if (x.has(n)) x.delete(n);
      else x.add(n);
      return x;
    });
  };
  const selectAll = () => setSel(allSel ? new Set() : new Set(names));

  const upload = async (files: FileList | null) => {
    if (!files) return;
    const CH = 1024 * 1024;
    try {
      for (const f of Array.from(files)) {
        const path = join(cwd, f.name);
        for (let off = 0; off < Math.max(f.size, 1); off += CH) {
          setProgress(`${f.name} — ${Math.min(100, Math.round(((off + CH) / Math.max(f.size, 1)) * 100))}%`);
          const last = off + CH >= f.size;
          await api(`/api/servers/${serverId}/files/upload?path=${encodeURIComponent(path)}&offset=${off}&size=${f.size}&last=${last ? 1 : 0}`, { method: "POST", raw: f.slice(off, off + CH) });
        }
      }
      toast.success("Unggah selesai");
      refresh();
    } catch (x) {
      toast.error(x instanceof Error ? x.message : "Unggah gagal");
    } finally {
      setProgress(null);
      if (fileInput.current) fileInput.current.value = "";
    }
  };

  const Tree = (
    <Card className="max-h-[70dvh] overflow-y-auto p-2">
      <TreeNode serverId={serverId} path="/" name="/ (root)" depth={0} cwd={cwd} onSelect={go} reloadKey={reloadKey} />
    </Card>
  );

  return (
    <div className="grid grid-cols-1 gap-4 lg:grid-cols-[240px_minmax(0,1fr)]">
      <div className="hidden lg:block">{Tree}</div>

      <Card className="min-w-0 overflow-hidden">
        {file ? (
          <div>
            <div className="flex flex-wrap items-center justify-between gap-2 border-b border-fg/10 px-3 py-2.5 sm:px-4">
              <div className="flex min-w-0 items-center gap-2 text-sm"><FileIcon className="h-4 w-4 shrink-0 text-neon-cyan" aria-hidden /><span className="truncate font-mono">{file.path}</span>{dirty && <span className="rounded-full border border-neon-cyan/40 px-2 py-0.5 text-[11px] text-neon-cyan">belum disimpan</span>}</div>
              <div className="flex gap-2">
                <Button size="sm" variant="primary" loading={saving} disabled={!dirty} onClick={() => void save()}><Save className="h-3.5 w-3.5" />Simpan</Button>
                <Button size="sm" variant="ghost" onClick={() => { if (!dirty || confirm("Buang perubahan?")) setFile(null); }}><X className="h-3.5 w-3.5" />Tutup</Button>
              </div>
            </div>
            <Editor
              height="60dvh"
              language={langOf(file.path)}
              theme={dark ? "vs-dark" : "light"}
              value={file.content}
              onChange={(v) => setFile((f) => (f ? { ...f, content: v ?? "" } : f))}
              onMount={(ed, monaco) => ed.addCommand(monaco.KeyMod.CtrlCmd | monaco.KeyCode.KeyS, () => saveRef.current())}
              options={{ minimap: { enabled: false }, fontSize: 13, fontFamily: "JetBrains Mono, monospace", scrollBeyondLastLine: false, automaticLayout: true, wordWrap: "on" }}
            />
          </div>
        ) : image ? (
          <div>
            <div className="flex items-center justify-between gap-2 border-b border-fg/10 px-3 py-2.5 sm:px-4">
              <span className="truncate font-mono text-sm">{image.path}</span>
              <Button size="sm" variant="ghost" onClick={() => setImage(null)}><X className="h-3.5 w-3.5" />Tutup</Button>
            </div>
            <div className="grid min-h-[300px] place-items-center bg-black p-4">
              {/* eslint-disable-next-line @next/next/no-img-element */}
              <img src={image.src} alt={baseName(image.path)} className="max-h-[60dvh] max-w-full rounded-lg" />
            </div>
          </div>
        ) : (
          <div>
            <div className="flex flex-wrap items-center justify-between gap-2 border-b border-fg/10 px-3 py-2.5 sm:px-4">
              <nav className="flex min-w-0 items-center gap-1 overflow-x-auto text-sm" aria-label="Lokasi">
                <button onClick={() => go("/")} className="shrink-0 rounded p-1 text-neon-cyan hover:bg-fg/5" aria-label="Root"><Home className="h-4 w-4" aria-hidden /></button>
                {crumbs.map((c, i) => (
                  <React.Fragment key={i}>
                    <ChevronRight className="h-3 w-3 shrink-0 text-muted" aria-hidden />
                    <button onClick={() => go("/" + crumbs.slice(0, i + 1).join("/"))} className="shrink-0 rounded px-1.5 py-0.5 hover:bg-fg/5">{c}</button>
                  </React.Fragment>
                ))}
              </nav>
              <div className="flex flex-wrap gap-2">
                <Button size="sm" variant="ghost" onClick={up} disabled={cwd === "/"} aria-label="Naik satu folder" className="whitespace-nowrap"><ArrowUp className="h-3.5 w-3.5" /><span className="whitespace-nowrap">Naik</span></Button>
                <Button size="sm" variant="ghost" onClick={refresh} aria-label="Muat ulang"><RefreshCw className="h-3.5 w-3.5" /></Button>
                <Button size="sm" onClick={() => openModal("newfile")}><FilePlus className="h-3.5 w-3.5" /><span className="hidden sm:inline">File</span></Button>
                <Button size="sm" onClick={() => openModal("newdir")}><FolderPlus className="h-3.5 w-3.5" /><span className="hidden sm:inline">Folder</span></Button>
                <Button size="sm" variant="primary" onClick={() => fileInput.current?.click()}><Upload className="h-3.5 w-3.5" />Unggah</Button>
                <input ref={fileInput} type="file" multiple hidden onChange={(e) => void upload(e.target.files)} />
              </div>
            </div>

            {sel.size > 0 && (
              <div className="flex flex-wrap items-center gap-2 border-b border-neon-cyan/30 bg-neon-cyan/10 px-3 py-2 text-sm sm:px-4">
                <span className="font-medium">{sel.size} dipilih</span>
                <Button size="sm" variant="ghost" onClick={selectAll}>{allSel ? "Batal pilih semua" : "Pilih semua"}</Button>
                <div className="ml-auto flex flex-wrap gap-2">
                  {sel.size === 1 && isArchive([...sel][0]) && (
                    <Button size="sm" onClick={() => { const n = [...sel][0]; openModal("extract", join(cwd, n), extractDefault(cwd, n)); }}><FolderOpen className="h-3.5 w-3.5" />Ekstrak</Button>
                  )}
                  <Button size="sm" onClick={() => openModal("move", undefined, cwd === "/" ? "" : cwd.slice(1))}><FolderInput className="h-3.5 w-3.5" />Pindah</Button>
                  <Button size="sm" onClick={() => openModal("archive", undefined, `arsip-${todayStamp()}.zip`)}><Archive className="h-3.5 w-3.5" />Kompres</Button>
                  <Button size="sm" variant="danger" onClick={() => setDel(selPaths)}><Trash2 className="h-3.5 w-3.5" />Hapus</Button>
                  <Button size="sm" variant="ghost" onClick={() => setSel(new Set())} aria-label="Kosongkan pilihan"><X className="h-3.5 w-3.5" /></Button>
                </div>
              </div>
            )}

            {job && (
              <div role="status" className="flex flex-wrap items-center justify-between gap-2 border-b border-neon-cyan/30 bg-neon-cyan/10 px-3 py-2 text-sm sm:px-4">
                <span className="min-w-0 truncate">
                  Mengekstrak <span className="font-mono">{job.name}</span>
                  {jobStatus ? ` — ${jobStatus.files} file${jobStatus.bytes ? `, ${formatBytes(jobStatus.bytes)}` : ""}` : "…"}
                </span>
                <Button size="sm" variant="ghost" loading={cancelling} disabled={cancelling} onClick={() => void cancelJob()}>Batalkan</Button>
              </div>
            )}
            {progress && <div className="border-b border-fg/10 bg-neon-cyan/10 px-4 py-2 text-xs text-neon-cyan">Mengunggah: {progress}</div>}
            {err && <div className="px-4 py-3 text-sm text-red-400">{err}</div>}

            <div className="max-h-[60dvh] overflow-auto lg:max-h-[62vh]">
              <table className="w-full text-sm">
                <thead className="sticky top-0 z-10 bg-bg/90 text-left text-xs uppercase tracking-wide text-muted backdrop-blur">
                  <tr>
                    <th className="w-10 px-3 py-2">
                      <button onClick={selectAll} aria-label="Pilih semua" className="grid place-items-center">
                        {allSel ? <CheckSquare className="h-4 w-4 text-neon-cyan" aria-hidden /> : <Square className="h-4 w-4" aria-hidden />}
                      </button>
                    </th>
                    <th className="px-2 py-2">Nama</th>
                    <th className="hidden px-2 py-2 sm:table-cell">Ukuran</th>
                    <th className="hidden px-2 py-2 md:table-cell">Diubah</th>
                    <th className="px-2 py-2 text-right">Aksi</th>
                  </tr>
                </thead>
                <tbody>
                  {entries === null && [0, 1, 2, 3].map((i) => <tr key={i}><td colSpan={5} className="px-4 py-2"><Skeleton className="h-6" /></td></tr>)}
                  {entries?.length === 0 && !err && <tr><td colSpan={5} className="px-4 py-10 text-center text-muted">Folder kosong</td></tr>}
                  {entries?.map((e) => {
                    const checked = sel.has(e.name);
                    return (
                      <tr key={e.name} className={cn("group border-t border-fg/5 hover:bg-fg/5", checked && "bg-neon-cyan/10")}>
                        <td className="px-3 py-2">
                          <button onClick={() => toggle(e.name)} aria-label={`Pilih ${e.name}`} className="grid place-items-center">
                            {checked ? <CheckSquare className="h-4 w-4 text-neon-cyan" aria-hidden /> : <Square className="h-4 w-4 text-muted" aria-hidden />}
                          </button>
                        </td>
                        <td className="px-2 py-2">
                          <button className="flex min-w-0 items-center gap-2 text-left" onClick={() => void openEntry(e)}>
                            {e.isDir ? <Folder className="h-4 w-4 shrink-0 text-neon-cyan" aria-hidden /> : isArchive(e.name) ? <Archive className="h-4 w-4 shrink-0 text-neon-cyan" aria-hidden /> : IMG[extOf(e.name)] ? <ImageIcon className="h-4 w-4 shrink-0 text-muted" aria-hidden /> : <FileIcon className="h-4 w-4 shrink-0 text-muted" aria-hidden />}
                            <span className="break-all">{e.name}</span>
                            {e.symlink && <span className="text-[10px] text-muted">symlink</span>}
                          </button>
                        </td>
                        <td className="hidden px-2 py-2 text-muted sm:table-cell">{e.isDir ? "—" : formatBytes(e.size)}</td>
                        <td className="hidden px-2 py-2 text-muted md:table-cell">{new Date(e.mtime * 1000).toLocaleString("id-ID", { dateStyle: "short", timeStyle: "short" })}</td>
                        <td className="px-2 py-2 text-right">
                          <div className="inline-flex gap-1">
                            {!e.isDir && isArchive(e.name) && (
                              <Button size="icon" variant="ghost" aria-label={`Ekstrak ${e.name}`} onClick={() => openModal("extract", join(cwd, e.name), extractDefault(cwd, e.name))}><FolderOpen className="h-3.5 w-3.5" /></Button>
                            )}
                            <Button size="icon" variant="ghost" aria-label={`Ubah nama ${e.name}`} onClick={() => openModal("rename", join(cwd, e.name), e.name)}><Pencil className="h-3.5 w-3.5" /></Button>
                            <Button size="icon" variant="ghost" aria-label={`Hapus ${e.name}`} onClick={() => setDel([join(cwd, e.name)])}><Trash2 className="h-3.5 w-3.5 text-red-400" /></Button>
                          </div>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </div>
        )}
      </Card>

      <Modal open={!!modal} onClose={() => { if (!busy) setModal(null); }} title={modal ? TITLE[modal.kind] : ""}>
        <form onSubmit={(e) => { e.preventDefault(); void submit(); }} className="space-y-4">
          <Field
            label={
              modal?.kind === "move" ? "Folder tujuan (dari root)"
                : modal?.kind === "archive" ? "Nama arsip"
                : modal?.kind === "extract" ? "Folder tujuan (dari root)"
                : "Nama"
            }
            hint={
              modal?.kind === "move" ? "Contoh: / untuk root, atau /plugins"
                : modal?.kind === "archive" ? `Dibuat di ${cwd}. Format dari akhiran: .zip atau .tar.gz`
                : modal?.kind === "extract" ? "Kosongkan untuk root (/). Folder dibuat bila belum ada; file dengan nama sama akan ditimpa."
                : undefined
            }
          >
            <Input value={nameVal} onChange={(e) => setNameVal(e.target.value)} autoFocus disabled={busy} />
          </Field>
          <div className="flex justify-end gap-2">
            <Button variant="ghost" onClick={() => setModal(null)} disabled={busy}>Batal</Button>
            <Button type="submit" variant="primary" loading={busy} disabled={busy}>{modal?.kind === "extract" ? "Ekstrak" : "Simpan"}</Button>
          </div>
        </form>
      </Modal>

      <Confirm
        open={!!del}
        danger
        title="Hapus permanen?"
        message={<>Yang akan dihapus ({del?.length ?? 0} item): <code className="break-all font-mono text-xs">{(del ?? []).slice(0, 5).join(", ")}{(del?.length ?? 0) > 5 ? " …" : ""}</code>. Tindakan ini tidak bisa dibatalkan.</>}
        confirmLabel="Hapus"
        onClose={() => setDel(null)}
        onConfirm={doDelete}
      />
    </div>
  );
}

// Nama folder tujuan default untuk ekstrak: folder bernama sama dengan arsip, dari root.
function extractDefault(cwd: string, name: string): string {
  const stem = stemOf(name);
  return (cwd === "/" ? "" : cwd.slice(1) + "/") + stem;
}
