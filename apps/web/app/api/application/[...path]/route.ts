import { papiHandle } from "@/lib/papi";
import { APPLICATION_ROUTES } from "@/lib/papi-application";

export const dynamic = "force-dynamic";

// API kompatibel Pterodactyl (Application API), autentikasi: Bearer API key kenverse_... jenis PLTA.
// Lihat docs/API.md. Batas per IP dan per key ada di papiHandle dan authenticateApiKey.
const handler = (req: Request) => papiHandle(req, "application", APPLICATION_ROUTES);

export const GET = handler;
export const POST = handler;
export const DELETE = handler;
