"use client";
import { useCallback, useEffect, useState } from "react";

export class ApiError extends Error {
  constructor(
    message: string,
    public status: number,
    public code?: string,
  ) {
    super(message);
  }
}

// Token CSRF: dipakai dari memori (sumbernya /api/auth/me, body "csrf").
// Cookie kv_csrf hanya cadangan, karena bisa tertinggal dari sesi lama.
let memCsrf: string | null = null;

function csrfFromCookie(): string {
  const m = document.cookie.match(/(?:^|; )kv_csrf=([^;]+)/);
  return m ? decodeURIComponent(m[1]) : "";
}

async function refreshCsrf(): Promise<string> {
  try {
    const r = await fetch("/api/auth/me", { credentials: "same-origin", cache: "no-store" });
    const d = await r.json().catch(() => null);
    if (d && typeof d.csrf === "string" && d.csrf) memCsrf = d.csrf;
  } catch {
    /* jaringan putus: pakai nilai yang ada */
  }
  return memCsrf ?? csrfFromCookie();
}

interface Opts {
  method?: string;
  body?: unknown;
  /** badan mentah (mis. potongan unggahan) */
  raw?: BodyInit;
}

async function send<T>(path: string, opts: Opts, retry: boolean): Promise<T> {
  const method = opts.method ?? "GET";
  const headers: Record<string, string> = {};
  if (method !== "GET") {
    headers["x-csrf-token"] = memCsrf ?? (csrfFromCookie() || (await refreshCsrf()));
  }
  let body: BodyInit | undefined;
  if (opts.body !== undefined) {
    headers["content-type"] = "application/json";
    body = JSON.stringify(opts.body);
  } else if (opts.raw !== undefined) {
    body = opts.raw;
  }
  const res = await fetch(path, { method, headers, body, credentials: "same-origin" });
  const data = await res.json().catch(() => null);
  if (!res.ok) {
    // Token basi (mis. sesi diganti di tab lain): segarkan sekali lalu coba lagi.
    if (retry && method !== "GET" && res.status === 403 && data?.error?.code === "bad_csrf") {
      await refreshCsrf();
      return send<T>(path, opts, false);
    }
    if (res.status === 401 && !location.pathname.startsWith("/login")) location.href = "/login";
    throw new ApiError(data?.error?.message ?? "Permintaan gagal", res.status, data?.error?.code);
  }
  return data as T;
}

export async function api<T = any>(path: string, opts: Opts = {}): Promise<T> {
  return send<T>(path, opts, true);
}

export function useApi<T>(path: string | null, intervalMs = 0) {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const load = useCallback(async () => {
    if (!path) return;
    try {
      setData(await api<T>(path));
      setError(null);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Gagal memuat");
    } finally {
      setLoading(false);
    }
  }, [path]);
  useEffect(() => {
    setLoading(true);
    void load();
    if (intervalMs > 0) {
      const t = setInterval(() => void load(), intervalMs);
      return () => clearInterval(t);
    }
  }, [load, intervalMs]);
  return { data, error, loading, reload: load, setData };
}
