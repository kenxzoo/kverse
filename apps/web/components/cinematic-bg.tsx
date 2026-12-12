"use client";
import * as React from "react";

/** Latar sinematik 3D murni CSS (ringan, tanpa library, otomatis dimatikan bila reduced-motion). */
export function CinematicBg() {
  return (
    <div aria-hidden className="cine pointer-events-none fixed inset-0 overflow-hidden">
      <div className="cine-glow" />
      <div className="cine-floor" />
      {[0, 1, 2, 3].map((i) => (
        <span key={i} className={`cine-hex cine-hex-${i}`}>
          <svg viewBox="0 0 100 100">
            <polygon points="50,4 93,27 93,73 50,96 7,73 7,27" />
            <polygon points="50,20 78,35 78,65 50,80 22,65 22,35" />
          </svg>
        </span>
      ))}
      <div className="cine-scan" />
    </div>
  );
}
