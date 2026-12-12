import { ChevronLeft } from "lucide-react";
import Link from "next/link";
import * as React from "react";
import { Card } from "@/components/ui/card";

/** Kerangka halaman form (dipakai untuk membuat & mengedit, menggantikan dialog). */
export function FormPage({ title, subtitle, back, children, aside }: { title: string; subtitle?: string; back: { href: string; label: string }; children: React.ReactNode; aside?: React.ReactNode }) {
  return (
    <div className="mx-auto w-full max-w-5xl">
      <Link href={back.href} className="mb-5 inline-flex items-center gap-1.5 text-sm text-muted transition-colors hover:text-fg">
        <ChevronLeft className="h-4 w-4" />
        {back.label}
      </Link>
      <div className="mb-6">
        <h1 className="font-display text-2xl font-bold tracking-tight sm:text-3xl">{title}</h1>
        {subtitle && <p className="mt-1.5 max-w-2xl text-sm text-muted">{subtitle}</p>}
      </div>
      <div className={aside ? "grid gap-6 lg:grid-cols-[1fr_300px]" : undefined}>
        <Card className="p-5 sm:p-7">{children}</Card>
        {aside && <aside className="space-y-4">{aside}</aside>}
      </div>
    </div>
  );
}

/** Judul bagian di dalam form. */
export function Section({ title, hint, children }: { title: string; hint?: string; children: React.ReactNode }) {
  return (
    <section className="space-y-4">
      <div className="border-b border-fg/10 pb-2">
        <h2 className="font-display text-sm font-semibold uppercase tracking-wider text-fg/80">{title}</h2>
        {hint && <p className="mt-0.5 text-xs text-muted">{hint}</p>}
      </div>
      {children}
    </section>
  );
}
