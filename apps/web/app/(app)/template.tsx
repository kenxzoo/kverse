"use client";
import { motion, useReducedMotion } from "framer-motion";

/** Transisi 3D setiap pindah halaman: naik, miring ke depan, dan membesar. Menghormati pengaturan reduced-motion. */
export default function Template({ children }: { children: React.ReactNode }) {
  const reduce = useReducedMotion();
  return (
    <motion.div
      style={{ transformPerspective: 1400, transformOrigin: "50% 0%" }}
      initial={reduce ? { opacity: 0 } : { opacity: 0, y: 22, rotateX: 12, scale: 0.97 }}
      animate={reduce ? { opacity: 1 } : { opacity: 1, y: 0, rotateX: 0, scale: 1 }}
      transition={{ duration: 0.55, ease: [0.22, 1, 0.36, 1] }}
    >
      {children}
    </motion.div>
  );
}
