import { redirect } from "next/navigation";
import { currentSession } from "@/lib/session";

export const dynamic = "force-dynamic";

export default async function AdminLayout({ children }: { children: React.ReactNode }) {
  const s = await currentSession();
  if (!s || s.user.role !== "ADMIN") redirect("/dashboard");
  return <>{children}</>;
}
