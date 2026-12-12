import { env } from "@/lib/env";
import { route } from "@/lib/http";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "none" }, async () => ({ allowRegistration: env().allowRegistration }));
