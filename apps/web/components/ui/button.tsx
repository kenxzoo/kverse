"use client";
import { cva, type VariantProps } from "class-variance-authority";
import { Loader2 } from "lucide-react";
import * as React from "react";
import { cn } from "@/lib/utils";

// Primer: warna solid dengan teks gelap agar kontras tinggi (tidak lagi gradien putih yang menelan teks).
const button = cva(
  "inline-flex items-center justify-center gap-2 rounded-xl text-sm font-medium transition-colors duration-150 disabled:pointer-events-none disabled:opacity-50 select-none whitespace-nowrap focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-neon-cyan",
  {
    variants: {
      variant: {
        primary: "bg-neon-cyan text-[#041014] font-semibold hover:bg-[#5ff7ff]",
        outline: "border border-fg/15 bg-fg/[0.03] text-fg hover:border-neon-cyan/50 hover:bg-fg/[0.06]",
        ghost: "text-fg/80 hover:bg-fg/10 hover:text-fg",
        danger: "bg-red-500 text-white hover:bg-red-400",
        success: "bg-emerald-500 text-white hover:bg-emerald-400",
      },
      size: { sm: "h-8 px-3 text-xs", md: "h-10 px-4", lg: "h-12 px-6 text-base", icon: "h-9 w-9" },
    },
    defaultVariants: { variant: "outline", size: "md" },
  },
);

export interface ButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement>, VariantProps<typeof button> {
  loading?: boolean;
}

export const Button = React.forwardRef<HTMLButtonElement, ButtonProps>(function Button(
  { className, variant, size, loading, children, disabled, type = "button", ...props },
  ref,
) {
  return (
    <button ref={ref} type={type} className={cn(button({ variant, size }), className)} disabled={disabled || loading} aria-busy={loading || undefined} {...props}>
      {loading ? <Loader2 className="h-4 w-4 animate-spin" aria-hidden /> : children}
    </button>
  );
});
