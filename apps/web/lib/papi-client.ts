import { prisma, type User } from "@kenverse/db";
import { audit } from "./audit";
import { rpc } from "./rpc";
import { buildDaemonConfig } from "./servers";
import { appServerInclude, nfErr, noContent, one, paged, PErr, readJson, ser, vErr, type PCtx, type PRoute } from "./papi";
import { parsePowerSignal } from "./papi-core";

// Endpoint PLTC, setara /api/client milik Pterodactyl. Hanya server milik pemilik key.
// "identifier" server adalah 8 karakter hex (shortId), sama seperti di Pterodactyl.

const IDENT = "(?<id>[0-9a-f]{8})";

/** Identifier yang bukan milik pemilik key dianggap tidak ada (404), agar keberadaannya tidak bocor. */
async function ownedServer(user: User, identifier: string) {
  const s = await prisma.server.findFirst({
    where: { shortId: identifier, ownerId: user.id },
    include: appServerInclude,
  });
  if (!s) throw nfErr();
  return s;
}

const identOf = (c: PCtx): string => {
  const id = c.m.groups?.id ?? "";
  if (!/^[0-9a-f]{8}$/.test(id)) throw nfErr();
  return id;
};

async function power(c: PCtx): Promise<Response> {
  const signal = parsePowerSignal(await readJson(c.req));
  if (!signal) throw vErr("signal: must be one of start, stop, restart, or kill");

  const s = await ownedServer(c.user, identOf(c));
  if (s.suspended && signal !== "stop" && signal !== "kill") {
    throw new PErr(403, "AuthorizationException", "This server has been suspended. Contact an administrator.");
  }
  if (signal === "start" || signal === "restart") {
    // pastikan daemon memakai konfigurasi terbaru, sama seperti panel
    const fresh = await prisma.server.findUniqueOrThrow({ where: { id: s.id }, include: appServerInclude });
    await rpc(s.nodeId, "server.sync", buildDaemonConfig(fresh));
  }
  await rpc(s.nodeId, "server.power", { serverId: s.id, action: signal });
  await audit({ user: c.user, ip: c.ip, req: c.req }, `apikey.server.power.${signal}`, "server", s.id, {
    name: s.name,
    via: "api",
    ref: c.key.id,
  });
  return noContent();
}

export const CLIENT_ROUTES: PRoute[] = [
  {
    method: "GET", re: /^(servers)?$/, kind: "PLTC", resource: "servers", need: "read",
    run: ({ req, user }) =>
      paged(
        req,
        "server",
        () => prisma.server.count({ where: { ownerId: user.id } }),
        (skip, take) =>
          prisma.server.findMany({
            where: { ownerId: user.id },
            orderBy: { createdAt: "desc" },
            skip,
            take,
            include: appServerInclude,
          }),
        (s) => ser.clientServer(s, user),
      ),
  },
  {
    method: "GET", re: new RegExp(`^servers/${IDENT}$`), kind: "PLTC", resource: "servers", need: "read",
    run: async (c) => one("server", ser.clientServer(await ownedServer(c.user, identOf(c)), c.user)),
  },
  {
    method: "POST", re: new RegExp(`^servers/${IDENT}/power$`), kind: "PLTC", resource: "power", need: "write",
    run: power,
  },
  {
    method: "GET", re: /^account$/, kind: "PLTC", resource: "servers", need: "read",
    run: async (c) => one("user", ser.account(c.user)),
  },
];
