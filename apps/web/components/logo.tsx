"use client";
import { motion } from "framer-motion";
import { cn } from "@/lib/utils";

/** Logo: heksagon monokrom dengan simbol prompt terminal (>_) berpendar neon. */
export function LogoMark({ size = 36 }: { size?: number }) {
  return (
    <motion.svg
      width={size}
      height={size}
      viewBox="0 0 48 48"
      fill="none"
      aria-hidden
      initial={{ opacity: 0, rotateY: -90 }}
      animate={{ opacity: 1, rotateY: 0 }}
      transition={{ duration: 0.9, ease: "easeOut" }}
      style={{ transformStyle: "preserve-3d" }}
    >
      <defs>
        <filter id="kv-glow" x="-30%" y="-30%" width="160%" height="160%">
          <feGaussianBlur stdDeviation="1.6" result="b" />
          <feMerge>
            <feMergeNode in="b" />
            <feMergeNode in="SourceGraphic" />
          </feMerge>
        </filter>
      </defs>
      <polygon points="24,3 43,13.5 43,34.5 24,45 5,34.5 5,13.5" strokeWidth="2" style={{ stroke: "rgb(var(--fg))", fill: "rgb(var(--bg))" }} />
      <polygon points="24,9 37,16.5 37,31.5 24,39 11,31.5 11,16.5" strokeWidth="1" strokeOpacity="0.35" style={{ stroke: "#00f0ff", fill: "none" }} />
      <path d="M15 19 L22 24 L15 29" strokeWidth="3" strokeLinecap="round" strokeLinejoin="round" filter="url(#kv-glow)" style={{ stroke: "#00f0ff", fill: "none" }} />
      <path d="M25 30 H34" strokeWidth="3" strokeLinecap="round" style={{ stroke: "rgb(var(--fg))" }} />
    </motion.svg>
  );
}

export function Logo({ className, collapsed }: { className?: string; collapsed?: boolean }) {
  return (
    <div className={cn("flex items-center gap-2.5", className)}>
      <LogoMark />
      {!collapsed && <span className="font-display text-xl font-bold tracking-tight gradient-text">kenverse</span>}
    </div>
  );
}
