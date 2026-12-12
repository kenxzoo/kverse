// Konversi egg format Pterodactyl (PTDL_v1/PTDL_v2) <-> skema egg kenverse.
// Modul murni (tanpa database) agar bisa diuji langsung. Lihat juga docs/PROTOCOL.md.
import { z } from "zod";

export type RuleType = "string" | "number" | "boolean" | "enum";
export interface Rules {
  type: RuleType;
  required: boolean;
  min?: number;
  max?: number;
  regex?: string;
  options?: string[];
}
export interface DraftVar {
  name: string;
  description: string | null;
  envKey: string;
  defaultValue: string;
  rules: Rules;
  userViewable: boolean;
  userEditable: boolean;
}
export interface DraftEgg {
  name: string;
  description: string | null;
  author: string | null;
  dockerImage: string;
  startup: string;
  stopType: "COMMAND" | "SIGNAL";
  stopValue: string;
  startupDoneRegex: string | null;
  installImage: string | null;
  installScript: string | null;
  fileDenylist: string[];
  variables: DraftVar[];
}

const flag = z.union([z.boolean(), z.number(), z.string()]).nullable().optional();
const ptdlSchema = z
  .object({
    meta: z.object({ version: z.string().optional() }).passthrough().optional(),
    name: z.string().trim().min(1, "name kosong").max(100),
    author: z.string().nullable().optional(),
    description: z.string().nullable().optional(),
    docker_images: z.record(z.string()).nullable().optional(),
    docker_image: z.string().nullable().optional(),
    startup: z.string().min(1, "startup kosong"),
    config: z
      .object({ stop: z.string().nullable().optional(), startup: z.union([z.string(), z.record(z.unknown())]).nullable().optional() })
      .passthrough()
      .nullable()
      .optional(),
    scripts: z
      .object({
        installation: z.object({ script: z.string().nullable().optional(), container: z.string().nullable().optional() }).passthrough().nullable().optional(),
      })
      .passthrough()
      .nullable()
      .optional(),
    file_denylist: z.array(z.string()).nullable().optional(),
    variables: z
      .array(
        z
          .object({
            name: z.string().min(1, "nama variabel kosong"),
            description: z.string().nullable().optional(),
            env_variable: z.string().min(1, "env_variable kosong"),
            default_value: z.string().nullable().optional(),
            user_viewable: flag,
            user_editable: flag,
            rules: z.string().nullable().optional(),
          })
          .passthrough(),
      )
      .nullable()
      .optional(),
  })
  .passthrough();

const truthy = (v: unknown) => v === true || v === 1 || v === "1" || v === "true";

export function escapeRegex(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/** Kebalikan escapeRegex: bila regex hanya berisi literal yang di-escape, kembalikan teks aslinya. */
export function unescapeRegexLiteral(re: string): string {
  const literal = re.replace(/\\([.*+?^${}()|[\]\\])/g, "$1");
  return escapeRegex(literal) === re ? literal : re;
}

/** Ubah string aturan Pterodactyl ("required|string|max:20") menjadi objek aturan kenverse. */
export function parseRules(s: string | null | undefined): Rules {
  const out: Rules = { type: "string", required: false };
  if (!s) return out;
  for (const raw of s.split("|")) {
    const t = raw.trim();
    if (!t) continue;
    const idx = t.indexOf(":");
    const key = idx === -1 ? t : t.slice(0, idx);
    const arg = idx === -1 ? "" : t.slice(idx + 1);
    switch (key) {
      case "required":
        out.required = true;
        break;
      case "string":
        out.type = "string";
        break;
      case "numeric":
      case "integer":
      case "number":
        out.type = "number";
        break;
      case "boolean":
        out.type = "boolean";
        break;
      case "in":
        out.type = "enum";
        out.options = arg.split(",").map((x) => x.trim()).filter(Boolean);
        break;
      case "min": {
        const n = Number(arg);
        if (Number.isFinite(n)) out.min = n;
        break;
      }
      case "max": {
        const n = Number(arg);
        if (Number.isFinite(n)) out.max = n;
        break;
      }
      case "regex": {
        const m = arg.match(/^\/(.*)\/([a-z]*)$/s);
        out.regex = m ? m[1] : arg;
        break;
      }
      default:
        break; // aturan lain (nullable, alpha_num, dll.) tidak punya padanan dan diabaikan
    }
  }
  return out;
}

/** Kebalikan parseRules: objek aturan kenverse -> string aturan Pterodactyl. */
export function buildRules(r: Rules): string {
  const parts: string[] = [r.required ? "required" : "nullable"];
  if (r.type === "enum") parts.push(`in:${(r.options ?? []).join(",")}`);
  else parts.push({ string: "string", number: "numeric", boolean: "boolean" }[r.type]);
  if (r.min !== undefined) parts.push(`min:${r.min}`);
  if (r.max !== undefined) parts.push(`max:${r.max}`);
  if (r.regex) parts.push(`regex:/${r.regex}/`);
  return parts.join("|");
}

function doneOf(startup: unknown): string | null {
  let o: unknown = startup;
  if (typeof startup === "string") {
    if (!startup.trim()) return null;
    try {
      o = JSON.parse(startup);
    } catch {
      return null;
    }
  }
  const done = (o as { done?: unknown } | null)?.done;
  const first = Array.isArray(done) ? done.find((x) => typeof x === "string" && x.length > 0) : done;
  return typeof first === "string" && first.length > 0 ? escapeRegex(first) : null;
}

function stopOf(s: string | null | undefined): { stopType: "COMMAND" | "SIGNAL"; stopValue: string } {
  const v = (s ?? "").trim();
  if (v.startsWith("^")) {
    const c = v.slice(1).toUpperCase();
    return { stopType: "SIGNAL", stopValue: c === "C" ? "SIGINT" : "SIGTERM" };
  }
  if (/^SIG[A-Z]+$/.test(v)) return { stopType: "SIGNAL", stopValue: v };
  return { stopType: "COMMAND", stopValue: v || "stop" };
}

/** Impor: JSON PTDL (v1/v2) -> draf egg kenverse. Melempar Error bila format tidak valid. */
export function ptdlToEgg(raw: unknown): DraftEgg {
  const j = ptdlSchema.parse(raw);
  const images = j.docker_images ? Object.values(j.docker_images) : [];
  const dockerImage = images[0] || j.docker_image || "";
  if (!dockerImage) throw new Error("docker_images kosong: egg Pterodactyl harus punya minimal satu image");
  const inst = j.scripts?.installation ?? null;
  return {
    name: j.name.trim(),
    description: j.description || null,
    author: j.author || null,
    dockerImage,
    startup: j.startup,
    ...stopOf(j.config?.stop),
    startupDoneRegex: doneOf(j.config?.startup),
    installImage: inst?.container || null,
    installScript: inst?.script || null,
    fileDenylist: j.file_denylist ?? [],
    variables: (j.variables ?? []).map((v) => ({
      name: v.name,
      description: v.description || null,
      envKey: v.env_variable,
      defaultValue: v.default_value ?? "",
      rules: parseRules(v.rules),
      userViewable: v.user_viewable === undefined || v.user_viewable === null ? true : truthy(v.user_viewable),
      userEditable: truthy(v.user_editable),
    })),
  };
}

export interface EggForExport {
  name: string;
  description: string | null;
  author: string | null;
  dockerImage: string;
  startup: string;
  stopType: "COMMAND" | "SIGNAL";
  stopValue: string;
  startupDoneRegex: string | null;
  installImage: string | null;
  installScript: string | null;
  fileDenylist: string[];
  variables: { name: string; description: string | null; envKey: string; defaultValue: string; rules: unknown; userViewable: boolean; userEditable: boolean }[];
}

/** Ekspor: egg kenverse -> JSON PTDL_v2 yang bisa diimpor ulang di Pterodactyl. */
export function eggToPtdl(e: EggForExport, now: Date = new Date()) {
  const stop = e.stopType === "SIGNAL" ? (e.stopValue === "SIGINT" ? "^C" : e.stopValue) : e.stopValue;
  return {
    _comment: "DIBUAT OTOMATIS OLEH KENVERSE SERVER CONTAINER — format PTDL_v2",
    meta: { version: "PTDL_v2" },
    exported_at: now.toISOString(),
    name: e.name,
    author: e.author || "kenverse",
    description: e.description || "",
    features: null,
    file_denylist: e.fileDenylist,
    docker_images: { [e.name]: e.dockerImage },
    startup: e.startup,
    config: {
      files: "{}",
      startup: JSON.stringify({ done: e.startupDoneRegex ? unescapeRegexLiteral(e.startupDoneRegex) : "", userInteraction: [] }),
      logs: "{}",
      stop,
    },
    scripts: {
      installation: { script: e.installScript || "", container: e.installImage || "alpine:3.4", entrypoint: "ash" },
    },
    variables: e.variables.map((v) => ({
      name: v.name,
      description: v.description || "",
      env_variable: v.envKey,
      default_value: v.defaultValue,
      user_viewable: v.userViewable,
      user_editable: v.userEditable,
      rules: buildRules({ type: "string", required: false, ...(v.rules as object) } as Rules),
    })),
  };
}
