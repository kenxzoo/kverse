"use client";
import { AnimatePresence, motion } from "framer-motion";
import { AlertCircle, CheckCircle2, Info, X } from "lucide-react";
import * as React from "react";
import { DISMISS_MS, pushToast, type ToastItem, type ToastKind } from "@/lib/toast-queue";

interface Api {
  success: (t: string) => void;
  error: (t: string) => void;
  info: (t: string) => void;
}

const Ctx = React.createContext<Api>({ success: () => {}, error: () => {}, info: () => {} });
export const useToast = () => React.useContext(Ctx);

const ICON: Record<ToastKind, React.ReactNode> = {
  success: <CheckCircle2 className="h-4 w-4 text-emerald-400" aria-hidden />,
  error: <AlertCircle className="h-4 w-4 text-red-400" aria-hidden />,
  info: <Info className="h-4 w-4 text-neon-cyan" aria-hidden />,
};

export function ToastProvider({ children }: { children: React.ReactNode }) {
  const [items, setItems] = React.useState<ToastItem[]>([]);
  const itemsRef = React.useRef<ToastItem[]>([]);
  const nextId = React.useRef(0);
  const timers = React.useRef(new Map<number, ReturnType<typeof setTimeout>>());

  const dismiss = React.useCallback((id: number) => {
    clearTimeout(timers.current.get(id));
    timers.current.delete(id);
    itemsRef.current = itemsRef.current.filter((t) => t.id !== id);
    setItems(itemsRef.current);
  }, []);

  const push = React.useCallback(
    (kind: ToastKind, text: string) => {
      const r = pushToast(itemsRef.current, kind, text, nextId.current + 1);
      if (r.created) nextId.current += 1;
      itemsRef.current = r.items;
      setItems(r.items);
      // Timer hilang diatur ulang setiap kali pesan (sama) muncul lagi.
      clearTimeout(timers.current.get(r.id));
      timers.current.set(r.id, setTimeout(() => dismiss(r.id), DISMISS_MS[kind]));
      // Toast yang keluar dari antrean ikut dibersihkan timer-nya.
      for (const [id, t] of timers.current) {
        if (!r.items.some((x) => x.id === id)) {
          clearTimeout(t);
          timers.current.delete(id);
        }
      }
    },
    [dismiss],
  );

  React.useEffect(() => {
    const map = timers.current;
    return () => {
      for (const t of map.values()) clearTimeout(t);
      map.clear();
    };
  }, []);

  const api = React.useMemo<Api>(
    () => ({ success: (t) => push("success", t), error: (t) => push("error", t), info: (t) => push("info", t) }),
    [push],
  );

  return (
    <Ctx.Provider value={api}>
      {children}
      <div className="pointer-events-none fixed bottom-4 right-4 z-[60] flex w-[calc(100vw-2rem)] max-w-sm flex-col gap-2" role="status" aria-live="polite">
        <AnimatePresence initial={false}>
          {items.map((t) => (
            <motion.div
              key={t.id}
              layout
              initial={{ opacity: 0, x: 40, scale: 0.95 }}
              animate={{ opacity: 1, x: 0, scale: 1 }}
              exit={{ opacity: 0, x: 40 }}
              className="glass pointer-events-auto flex items-start gap-3 rounded-xl bg-bg/90 px-4 py-3 text-sm shadow-lg"
            >
              <span className="mt-0.5">{ICON[t.kind]}</span>
              <span className="min-w-0 flex-1 break-words">{t.text}</span>
              <button onClick={() => dismiss(t.id)} aria-label="Tutup notifikasi" className="-mr-1 rounded p-0.5 text-muted hover:text-fg">
                <X className="h-3.5 w-3.5" aria-hidden />
              </button>
            </motion.div>
          ))}
        </AnimatePresence>
      </div>
    </Ctx.Provider>
  );
}
