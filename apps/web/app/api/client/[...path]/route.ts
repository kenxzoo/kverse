import { papiHandle } from "@/lib/papi";
import { CLIENT_ROUTES } from "@/lib/papi-client";

export const dynamic = "force-dynamic";

// API kompatibel Pterodactyl (Client API), autentikasi: Bearer API key kenverse_... jenis PLTC.
// Hanya server milik pemilik key. Lihat docs/API.md.
const handler = (req: Request) => papiHandle(req, "client", CLIENT_ROUTES);

export const GET = handler;
export const POST = handler;
