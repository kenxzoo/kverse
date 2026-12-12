import { randomBytes } from "node:crypto";
import { z } from "zod";
import { prisma } from "@kenverse/db";
import { audit } from "./audit";
import { HttpError, mapDbError } from "./http";
import { hashPassword } from "./password";
import { isNodeOnline, rpc } from "./rpc";
import { buildDaemonConfig } from "./servers";
import { checkValue, descSchema, emailSchema, nameSchema, passwordSchema, usernameSchema } from "./schemas";
import {
  appServerInclude, eggInclude, idParam, ser, nodeInclude, nodeMemCap, nodeDiskCap, nfErr, noContent, one, paged,
  readJson, userSelect, vErr, type AppServer, type PCtx, type PRoute,
} from "./papi";
import { parseId, parsePortRanges, pickDeployment, limitsError, type DeployNode, type PortRange } from "./papi-core";

// Endpoint PLTA, setara /api/application milik Pterodactyl. Autentikasi: API key kenverse_... dengan jenis PLTA.
// ID di sini adalah ID angka (id), bukan UUID. UUID tetap ada sebagai field "uuid".

const ID = "(?<id>\\d{1,10})";

const findServer = async (extId: number): Promise<AppServer> => {
  const s = await prisma.server.findUnique({ where: { extId }, include: appServerInclude });
  if (!s) throw nfErr();
  return s;
};

const findNode = async (extId: number) => {
  const n = await prisma.node.findUnique({ where: { extId }, include: nodeInclude });
  if (!n) throw nfErr();
  return n;
};

const findNest = async (extId: number) => {
  const n = await prisma.nest.findUnique({ where: { extId } });
  if (!n) throw nfErr();
  return n;
};

const findUser = async (extId: number) => {
  const u = await prisma.user.findUnique({ where: { extId }, select: userSelect });
  if (!u) throw nfErr();
  return u;
};

// ───────────── Pembuatan server ─────────────

const createServerBody = z.object({
  name: nameSchema,
  description: descSchema.optional(),
  user: z.number().int().positive(),
  egg: z.number().int().positive(),
  docker_image: z.string().min(1).max(255).regex(/^[A-Za-z0-9][A-Za-z0-9._/:@-]*$/).optional(),
  startup: z.string().min(1).max(2000).regex(/^[\x20-\x7E]+$/).optional(),
  // nilai variabel egg. Kunci yang bukan variabel egg diabaikan.
  environment: z.record(z.string().max(100), z.union([z.string().max(4096), z.number(), z.boolean()])).default({}),
  limits: z.object({
    memory: z.number().int(),
    swap: z.number().int(),
    disk: z.number().int(),
    io: z.number().int().optional(), // diterima, tidak dipakai: kenverse belum punya batas I/O
    cpu: z.number().int(),
  }),
  feature_limits: z
    .object({ databases: z.number().int().optional(), allocations: z.number().int().optional(), backups: z.number().int().optional() })
    .optional(), // diterima, tidak dipakai
  allocation: z.object({ default: z.number().int().positive() }).optional(),
  deploy: z
    .object({
      locations: z.array(z.number().int().positive()).min(1).max(100),
      dedicated_ip: z.boolean().default(false),
      port_range: z.array(z.string().max(20)).max(100).default([]),
    })
    .optional(),
  start_on_completion: z.boolean().default(false), // diterima; server dipasang lewat daemon seperti biasa
});

type Lim = { memoryMb: number; swapMb: number; diskMb: number; cpuPercent: number };

/** Kandidat node untuk deploy: node di lokasi yang diminta, dengan sisa kapasitas dan alokasi bebas. */
async function deployCandidates(locations: number[]): Promise<DeployNode[]> {
  const nodes = await prisma.node.findMany({
    where: { maintenance: false, location: { extId: { in: locations } } },
    include: {
      location: { select: { extId: true } },
      allocations: { where: { serverId: null }, select: { id: true, port: true } },
    },
    orderBy: { name: "asc" },
  });
  const used = await prisma.server.groupBy({
    by: ["nodeId"],
    where: { nodeId: { in: nodes.map((n) => n.id) } },
    _sum: { memoryMb: true, diskMb: true },
  });
  const usedBy = new Map(used.map((u) => [u.nodeId, u._sum]));
  return nodes.map((n) => {
    const u = usedBy.get(n.id);
    return {
      id: n.id,
      locationExtId: n.location.extId,
      maintenance: n.maintenance,
      memFree: nodeMemCap(n) - (u?.memoryMb ?? 0),
      diskFree: nodeDiskCap(n) - (u?.diskMb ?? 0),
      allocs: n.allocations.map((a) => ({ id: a.id, port: a.port })),
    };
  });
}

async function placeByDeploy(
  d: { locations: number[]; dedicated_ip: boolean; port_range: string[] },
  lim: Lim,
): Promise<{ nodeId: string; allocationId: string }> {
  if (d.dedicated_ip) throw vErr("deploy.dedicated_ip: belum didukung kenverse, isi false");
  let ranges: PortRange[];
  try {
    ranges = parsePortRanges(d.port_range);
  } catch (e) {
    throw vErr(`deploy.port_range: ${(e as Error).message}`);
  }
  const found = pickDeployment(await deployCandidates(d.locations), {
    locations: d.locations,
    memoryMb: lim.memoryMb,
    diskMb: lim.diskMb,
    ranges,
  });
  if (!found) throw vErr("deploy: tidak ada node dengan kapasitas dan port yang cocok di lokasi tersebut");
  return found;
}

async function placeByAllocation(a: { default: number } | undefined): Promise<{ nodeId: string; allocationId: string }> {
  if (!a) throw vErr("allocation.default atau deploy wajib diisi");
  const alloc = await prisma.allocation.findUnique({
    where: { extId: a.default },
    select: { id: true, nodeId: true, serverId: true },
  });
  if (!alloc || alloc.serverId) throw vErr("allocation.default: tidak tersedia");
  return { nodeId: alloc.nodeId, allocationId: alloc.id };
}

/** Node harus tidak maintenance dan kapasitasnya cukup, sama seperti aturan panel. */
async function checkCapacity(nodeId: string, lim: Lim) {
  const node = await prisma.node.findUniqueOrThrow({ where: { id: nodeId } });
  if (node.maintenance) throw vErr("node sedang maintenance");
  const used = await prisma.server.aggregate({ where: { nodeId }, _sum: { memoryMb: true, diskMb: true } });
  if ((used._sum.memoryMb ?? 0) + lim.memoryMb > nodeMemCap(node)) {
    throw vErr(`memory: node tidak cukup (kapasitas ${nodeMemCap(node)} MB)`);
  }
  if ((used._sum.diskMb ?? 0) + lim.diskMb > nodeDiskCap(node)) {
    throw vErr(`disk: node tidak cukup (kapasitas ${nodeDiskCap(node)} MB)`);
  }
  return node;
}

async function createServer(c: PCtx): Promise<Response> {
  const body = createServerBody.parse(await readJson(c.req));
  const lim: Lim = {
    memoryMb: body.limits.memory,
    swapMb: body.limits.swap,
    diskMb: body.limits.disk,
    cpuPercent: body.limits.cpu,
  };
  const limErr = limitsError({ memory: body.limits.memory, swap: body.limits.swap, disk: body.limits.disk, cpu: body.limits.cpu });
  if (limErr) throw vErr(limErr);

  const [egg, owner] = await Promise.all([
    prisma.egg.findUnique({ where: { extId: body.egg }, include: { variables: true } }),
    prisma.user.findUnique({ where: { extId: body.user }, select: { id: true } }),
  ]);
  if (!egg) throw vErr("egg: tidak ditemukan");
  if (!owner) throw vErr("user: tidak ditemukan");

  const placed = body.deploy ? await placeByDeploy(body.deploy, lim) : await placeByAllocation(body.allocation);
  const node = await checkCapacity(placed.nodeId, lim);

  // nilai variabel: dari environment bila ada, selain itu default egg. Aturan egg tetap dicek.
  const values: { eggVariableId: string; value: string }[] = [];
  for (const v of egg.variables) {
    const raw = body.environment[v.envKey];
    const val = raw === undefined ? v.defaultValue : String(raw);
    const err = checkValue(v.rules, val);
    if (err) throw vErr(`environment.${v.envKey}: ${err}`);
    values.push({ eggVariableId: v.id, value: val });
  }

  // image dan startup hanya disimpan bila berbeda dari egg
  const imageOverride = body.docker_image && body.docker_image !== egg.dockerImage ? body.docker_image : null;
  const startupOverride = body.startup && body.startup !== egg.startup ? body.startup : null;

  let created: { id: string } | null = null;
  for (let i = 0; i < 5 && !created; i++) {
    try {
      created = await prisma.$transaction(async (tx) => {
        const s = await tx.server.create({
          data: {
            shortId: randomBytes(4).toString("hex"),
            name: body.name,
            description: body.description ?? null,
            ownerId: owner.id,
            nodeId: node.id,
            eggId: egg.id,
            memoryMb: lim.memoryMb,
            swapMb: lim.swapMb,
            cpuPercent: lim.cpuPercent,
            diskMb: lim.diskMb,
            primaryAllocationId: placed.allocationId,
            imageOverride,
            startupOverride,
            variables: { create: values },
          },
          select: { id: true },
        });
        const claimed = await tx.allocation.updateMany({ where: { id: placed.allocationId, serverId: null }, data: { serverId: s.id } });
        if (claimed.count !== 1) throw vErr("allocation: baru saja dipakai server lain");
        return s;
      });
    } catch (e) {
      // tabrakan shortId acak: coba lagi. Selain itu teruskan sebagai error biasa.
      if ((e as { code?: string }).code === "P2002" && i < 4 && !(await prisma.allocation.findFirst({ where: { id: placed.allocationId, serverId: { not: null } } }))) continue;
      throw mapDbError(e);
    }
  }
  if (!created) throw new HttpError(500, "Gagal membuat server", "internal");

  const full = await prisma.server.findUniqueOrThrow({ where: { id: created.id }, include: appServerInclude });
  try {
    await rpc(node.id, "server.create", buildDaemonConfig(full), 20000);
  } catch (e) {
    // daemon menolak atau offline: batalkan baris database agar alokasi bebas lagi
    await prisma.server.delete({ where: { id: created.id } }).catch(() => undefined);
    throw e;
  }
  await audit({ user: c.user, ip: c.ip, req: c.req }, "apikey.server.create", "server", created.id, {
    name: body.name,
    node: node.name,
    egg: egg.name,
    via: "api",
    ref: c.key.id,
  });
  return one("server", ser.server(full), 201);
}

async function deleteServer(c: PCtx): Promise<Response> {
  const s = await findServer(idParam(c.m, "id", parseId));
  const force = ["1", "true"].includes(new URL(c.req.url).searchParams.get("force") ?? "");
  if (await isNodeOnline(s.nodeId)) {
    try {
      await rpc(s.nodeId, "server.delete", { serverId: s.id }, 20000);
    } catch (e) {
      if (!force) throw e;
    }
  } else if (!force) {
    throw new HttpError(503, "Node sedang offline. Tambahkan ?force=true untuk menghapus data panel saja.", "node_offline");
  }
  await prisma.server.delete({ where: { id: s.id } });
  await audit({ user: c.user, ip: c.ip, req: c.req }, "apikey.server.delete", "server", s.id, {
    name: s.name,
    force,
    via: "api",
    ref: c.key.id,
  });
  return noContent();
}

// ───────────── Pengguna ─────────────

const createUserBody = z.object({
  email: emailSchema,
  username: usernameSchema,
  password: passwordSchema,
  root_admin: z.boolean().default(false),
  first_name: z.string().max(100).optional(), // diterima, tidak disimpan: kenverse belum punya nama depan/belakang
  last_name: z.string().max(100).optional(),
  language: z.string().max(10).optional(),
});

async function createUser(c: PCtx): Promise<Response> {
  const body = createUserBody.parse(await readJson(c.req));
  try {
    const u = await prisma.user.create({
      data: {
        email: body.email,
        username: body.username.toLowerCase(),
        role: body.root_admin ? "ADMIN" : "USER",
        passwordHash: await hashPassword(body.password),
      },
      select: userSelect,
    });
    await audit({ user: c.user, ip: c.ip, req: c.req }, "apikey.user.create", "user", u.id, {
      username: u.username,
      role: u.role,
      via: "api",
      ref: c.key.id,
    });
    return one("user", ser.user(u), 201);
  } catch (e) {
    throw mapDbError(e);
  }
}

// ───────────── Tabel rute ─────────────

export const APPLICATION_ROUTES: PRoute[] = [
  // server
  {
    method: "GET", re: /^servers$/, kind: "PLTA", resource: "servers", need: "read",
    run: ({ req }) =>
      paged(
        req,
        "server",
        () => prisma.server.count(),
        (skip, take) => prisma.server.findMany({ orderBy: { extId: "asc" }, skip, take, include: appServerInclude }),
        ser.server,
      ),
  },
  {
    method: "GET", re: new RegExp(`^servers/${ID}$`), kind: "PLTA", resource: "servers", need: "read",
    run: async ({ m }) => one("server", ser.server(await findServer(idParam(m, "id", parseId)))),
  },
  { method: "POST", re: /^servers$/, kind: "PLTA", resource: "servers", need: "write", run: createServer },
  { method: "DELETE", re: new RegExp(`^servers/${ID}$`), kind: "PLTA", resource: "servers", need: "write", run: deleteServer },

  // node
  {
    method: "GET", re: /^nodes$/, kind: "PLTA", resource: "nodes", need: "read",
    run: ({ req }) =>
      paged(
        req,
        "node",
        () => prisma.node.count(),
        (skip, take) => prisma.node.findMany({ orderBy: { extId: "asc" }, skip, take, include: nodeInclude }),
        ser.node,
      ),
  },
  {
    method: "GET", re: new RegExp(`^nodes/${ID}$`), kind: "PLTA", resource: "nodes", need: "read",
    run: async ({ m }) => one("node", ser.node(await findNode(idParam(m, "id", parseId)))),
  },

  // lokasi
  {
    method: "GET", re: /^locations$/, kind: "PLTA", resource: "locations", need: "read",
    run: ({ req }) =>
      paged(
        req,
        "location",
        () => prisma.location.count(),
        (skip, take) => prisma.location.findMany({ orderBy: { extId: "asc" }, skip, take }),
        ser.location,
      ),
  },
  {
    method: "GET", re: new RegExp(`^locations/${ID}$`), kind: "PLTA", resource: "locations", need: "read",
    run: async ({ m }) => {
      const l = await prisma.location.findUnique({ where: { extId: idParam(m, "id", parseId) } });
      if (!l) throw nfErr();
      return one("location", ser.location(l));
    },
  },

  // nest dan egg
  {
    method: "GET", re: /^nests$/, kind: "PLTA", resource: "nests", need: "read",
    run: ({ req }) =>
      paged(
        req,
        "nest",
        () => prisma.nest.count(),
        (skip, take) => prisma.nest.findMany({ orderBy: { extId: "asc" }, skip, take }),
        ser.nest,
      ),
  },
  {
    method: "GET", re: new RegExp(`^nests/${ID}$`), kind: "PLTA", resource: "nests", need: "read",
    run: async ({ m }) => one("nest", ser.nest(await findNest(idParam(m, "id", parseId)))),
  },
  {
    method: "GET", re: new RegExp(`^nests/${ID}/eggs$`), kind: "PLTA", resource: "eggs", need: "read",
    run: async ({ req, m }) => {
      const nest = await findNest(idParam(m, "id", parseId));
      return paged(
        req,
        "egg",
        () => prisma.egg.count({ where: { nestId: nest.id } }),
        (skip, take) => prisma.egg.findMany({ where: { nestId: nest.id }, orderBy: { extId: "asc" }, skip, take, include: eggInclude }),
        ser.egg,
      );
    },
  },
  {
    method: "GET", re: new RegExp(`^nests/${ID}/eggs/(?<egg>\\d{1,10})$`), kind: "PLTA", resource: "eggs", need: "read",
    run: async ({ m }) => {
      const nest = await findNest(idParam(m, "id", parseId));
      const egg = await prisma.egg.findUnique({ where: { extId: idParam(m, "egg", parseId) }, include: eggInclude });
      if (!egg || egg.nestId !== nest.id) throw nfErr();
      return one("egg", ser.egg(egg));
    },
  },

  // pengguna
  {
    method: "GET", re: /^users$/, kind: "PLTA", resource: "users", need: "read",
    run: ({ req }) =>
      paged(
        req,
        "user",
        () => prisma.user.count(),
        (skip, take) => prisma.user.findMany({ orderBy: { extId: "asc" }, skip, take, select: userSelect }),
        ser.user,
      ),
  },
  {
    method: "GET", re: new RegExp(`^users/${ID}$`), kind: "PLTA", resource: "users", need: "read",
    run: async ({ m }) => one("user", ser.user(await findUser(idParam(m, "id", parseId)))),
  },
  { method: "POST", re: /^users$/, kind: "PLTA", resource: "users", need: "write", run: createUser },
];
