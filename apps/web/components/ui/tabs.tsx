"use client";
import { motion } from "framer-motion";
import * as React from "react";
import { cn } from "@/lib/utils";

export function Tabs({ tabs, value, onChange, id }: { tabs: { key: string; label: string; icon?: React.ReactNode }[]; value: string; onChange: (k: string) => void; id: string }) {
  return (
    <div role="tablist" className="glass flex w-full max-w-full gap-1 overflow-x-auto rounded-xl p-1 sm:inline-flex sm:w-auto">
      {tabs.map((t) => (
        <button
          key={t.key}
          role="tab"
          aria-selected={value === t.key}
          onClick={() => onChange(t.key)}
          className={cn("relative flex items-center gap-2 rounded-lg px-4 py-2 text-sm font-medium transition-colors", value === t.key ? "text-white" : "text-muted hover:text-fg")}
        >
          {value === t.key && (
            <motion.span layoutId={`tab-${id}`} className="absolute inset-0 rounded-lg bg-gradient-to-r from-neon-cyan/80 via-neon-violet/80 to-neon-pink/80 shadow-glow" transition={{ type: "spring", damping: 28, stiffness: 340 }} />
          )}
          <span className="relative flex items-center gap-2">
            {t.icon}
            {t.label}
          </span>
        </button>
      ))}
    </div>
  );
}
