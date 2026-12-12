import { redirect } from "next/navigation";
import { currentSession } from "@/lib/session";
import { LoginView } from "./login-view";

export const dynamic = "force-dynamic";
export const metadata = { title: "Masuk" };

export default async function LoginPage() {
  if (await currentSession()) redirect("/dashboard");
  return <LoginView />;
}
