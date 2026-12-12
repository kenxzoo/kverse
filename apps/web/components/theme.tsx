"use client";
import { Moon, Sun } from "lucide-react";
import * as React from "react";
import { Button } from "@/components/ui/button";

export function useTheme() {
  const [dark, setDark] = React.useState(true);
  React.useEffect(() => setDark(document.documentElement.classList.contains("dark")), []);
  const toggle = React.useCallback(() => {
    const next = !document.documentElement.classList.contains("dark");
    document.documentElement.classList.toggle("dark", next);
    try {
      localStorage.setItem("kv-theme", next ? "dark" : "light");
    } catch {
      /* penyimpanan dinonaktifkan */
    }
    setDark(next);
  }, []);
  return { dark, toggle };
}

export function ThemeToggle() {
  const { dark, toggle } = useTheme();
  return (
    <Button variant="outline" size="icon" onClick={toggle} aria-label={dark ? "Ganti ke tema terang" : "Ganti ke tema gelap"} title={dark ? "Tema terang" : "Tema gelap"}>
      {dark ? <Sun className="h-4 w-4 text-amber-300" /> : <Moon className="h-4 w-4 text-neon-violet" />}
    </Button>
  );
}
