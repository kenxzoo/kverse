import { NextResponse } from "next/server";
import { HttpError, route } from "@/lib/http";
import { daemonBinary } from "@/lib/installScript";

export const dynamic = "force-dynamic";

export const GET = route({ auth: "none", limit: { key: "dl-daemon", max: 20, windowSec: 60 } }, async ({ req }) => {
  const arch = new URL(req.url).searchParams.get("arch");
  if (arch !== "amd64" && arch !== "arm64") throw new HttpError(400, "arch harus amd64 atau arm64", "validation");
  const bin = await daemonBinary(arch);
  if (!bin) throw new HttpError(503, "Binary daemon tidak tersedia", "no_daemon");
  return new NextResponse(new Uint8Array(bin.buf), {
    headers: { "content-type": "application/octet-stream", "content-length": String(bin.buf.length), "x-sha256": bin.sha, "cache-control": "no-store" },
  });
});
