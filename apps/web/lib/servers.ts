import { Prisma, prisma } from "@kenverse/db";
import type { User } from "@kenverse/db";
import { HttpError, notFound, uuid } from "./http";
import { redis } from "./redis";
import { isNodeOnline } from "./rpc";

export const serverInclude = {
  egg: { include: { variables: true } },
  node: { include: { location: true } },
  variables: true,
  allocations: true,
  primaryAllocation: true,
} satisfies Prisma.ServerInclude;

export type FullServer = Prisma.ServerGetPayload<{ include: typeof serverInclude }>;

export async function getServerFor(user: User, id: string): Promise<FullServer> {
  const s = await prisma.server.findUnique({ where: { id: uuid(id, "Server") }, include: serverInclude });
  if (!s || (user.role !== "ADMIN" && s.ownerId !== user.id)) throw notFound("Server");
  return s;
}

/** Nilai env akhir: default egg ditimpa nilai server. */
export function buildEnv(s: FullServer): Record<string, string> {
  const env: Record<string, string> = {};
  for (const v of s.egg.variables) env[v.envKey] = v.defaultValue;
  for (const sv of s.variables) {
    const ev = s.egg.variables.find((x) => x.id === sv.eggVariableId);
    if (ev) env[ev.envKey] = sv.value;
  }
  return env;
}

/** Konfigurasi yang dikirim ke daemon (server.create / server.sync). */
export function buildDaemonConfig(s: FullServer) {
  const prim = s.primaryAllocation ?? s.allocations[0];
  if (!prim) throw new HttpError(400, "Server belum punya alokasi port", "no_allocation");
  return {
    serverId: s.id,
    shortId: s.shortId,
    name: s.name,
    image: s.imageOverride ?? s.egg.dockerImage,
    startup: s.startupOverride ?? s.egg.startup,
    stopType: s.egg.stopType,
    stopValue: s.egg.stopValue,
    doneRegex: s.egg.startupDoneRegex ?? "",
    env: buildEnv(s),
    memoryMb: s.memoryMb,
    swapMb: s.swapMb,
    cpuPercent: s.cpuPercent,
    diskMb: s.diskMb,
    pidsLimit: s.pidsLimit,
    allocations: s.allocations.map((a) => ({ ip: a.ip, port: a.port })),
    primary: { ip: prim.ip, port: prim.port },
    installImage: s.egg.installImage ?? "",
    installScript: s.egg.installScript ?? "",
    denylist: s.egg.fileDenylist,
    uploadLimitMb: s.node.uploadLimitMb,
  };
}

export interface LiveStats {
  cpu: number;
  memBytes: number;
  memLimit: number;
  netRx: number;
  netTx: number;
  diskBytes: number;
  ts: number;
}

export async function getStats(ids: string[]): Promise<Record<string, LiveStats | null>> {
  const out: Record<string, LiveStats | null> = {};
  if (ids.length === 0) return out;
  const vals = await redis().mget(ids.map((i) => `srv:${i}:stats`));
  ids.forEach((id, i) => {
    try {
      out[id] = vals[i] ? (JSON.parse(vals[i] as string) as LiveStats) : null;
    } catch {
      out[id] = null;
    }
  });
  return out;
}

export async function toDTO(s: FullServer, user: User, opts: { stats?: LiveStats | null; online?: boolean } = {}) {
  const prim = s.primaryAllocation ?? s.allocations[0];
  const admin = user.role === "ADMIN";
  const nodeOnline = opts.online ?? (await isNodeOnline(s.nodeId));
  const vars = s.egg.variables
    .filter((v) => admin || v.userViewable)
    .map((v) => ({
      id: v.id,
      name: v.name,
      description: v.description,
      envKey: v.envKey,
      rules: v.rules,
      editable: admin || v.userEditable,
      value: s.variables.find((x) => x.eggVariableId === v.id)?.value ?? v.defaultValue,
    }));
  return {
    id: s.id,
    shortId: s.shortId,
    name: s.name,
    description: s.description,
    status: s.status,
    suspended: s.suspended,
    ownerId: s.ownerId,
    limits: { memoryMb: s.memoryMb, swapMb: s.swapMb, cpuPercent: s.cpuPercent, diskMb: s.diskMb },
    node: { id: s.nodeId, name: s.node.name, location: s.node.location.short, online: nodeOnline },
    egg: { id: s.eggId, name: s.egg.name },
    address: prim ? { host: prim.alias ?? prim.ip, port: prim.port } : null,
    variables: vars,
    stats: opts.stats ?? null,
    createdAt: s.createdAt,
  };
}
