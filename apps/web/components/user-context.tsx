"use client";
import * as React from "react";
import type { Me } from "@/lib/types";

const Ctx = React.createContext<Me | null>(null);
export const UserProvider = Ctx.Provider;
export function useUser(): Me {
  const u = React.useContext(Ctx);
  if (!u) throw new Error("UserProvider belum dipasang");
  return u;
}
