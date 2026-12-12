import type { Config } from "tailwindcss";

// Warna selain hitam-putih dipetakan ke aksen neon / putih agar UI tetap monokrom + neon.
const solid = (hex: string) =>
  Object.fromEntries([50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 950].map((k) => [k, hex]));

const config: Config = {
  darkMode: "class",
  content: ["./app/**/*.{ts,tsx}", "./components/**/*.{ts,tsx}", "./lib/**/*.{ts,tsx}"],
  theme: {
    extend: {
      colors: {
        bg: "rgb(var(--bg) / <alpha-value>)",
        fg: "rgb(var(--fg) / <alpha-value>)",
        muted: "rgb(var(--muted) / <alpha-value>)",
        neon: { cyan: "#00f0ff", violet: "#ffffff", pink: "#9ef7ff" },
        emerald: solid("#00f0ff"),
        cyan: solid("#00f0ff"),
        sky: solid("#9ef7ff"),
        blue: solid("#9ef7ff"),
        violet: solid("#ffffff"),
        purple: solid("#ffffff"),
        pink: solid("#9ef7ff"),
        amber: solid("#e5e5e5"),
        yellow: solid("#e5e5e5"),
        red: solid("#ff2e63"),
      },
      fontFamily: {
        sans: ["Inter", "ui-sans-serif", "system-ui", "sans-serif"],
        display: ['"Space Grotesk"', "Inter", "ui-sans-serif", "system-ui", "sans-serif"],
        mono: ['"JetBrains Mono"', "ui-monospace", "SFMono-Regular", "Menlo", "monospace"],
      },
      boxShadow: {
        glow: "0 0 24px -4px rgb(0 240 255 / 0.45)",
        "glow-violet": "0 0 24px -4px rgb(255 255 255 / 0.35)",
        "glow-pink": "0 0 24px -4px rgb(158 247 255 / 0.45)",
      },
      keyframes: {
        shimmer: { "100%": { transform: "translateX(100%)" } },
        float: { "0%,100%": { transform: "translateY(0)" }, "50%": { transform: "translateY(-6px)" } },
      },
      animation: { shimmer: "shimmer 1.6s infinite", float: "float 5s ease-in-out infinite" },
    },
  },
  plugins: [],
};

export default config;
