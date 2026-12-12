import { redirect } from "next/navigation";
import { AppShell } from "@/components/app-shell";
import { currentSession } from "@/lib/session";

export const dynamic = "force-dynamic";

export default async function AppLayout({ children }: { children: React.ReactNode }) {
  const s = await currentSession();
  if (!s) redirect("/login");
  const u = s.user;
  return (
    <AppShell user={{ id: u.id, email: u.email, username: u.username, role: u.role, totpEnabled: u.totpEnabled }}>
      {children}
    </AppShell>
  );
}
