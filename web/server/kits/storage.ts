/**
 * Kit bundle files on disk (STORAGE_DIR/kits/<kit>/<version>/) and reading a bundle's
 * files into a manifest. A version's folder is written once and never changed.
 */
import { existsSync, mkdirSync, readFileSync, readdirSync, statSync, writeFileSync } from "node:fs";
import path from "node:path";
import JSZip from "jszip";
import { HttpError } from "../errors";
import { KitManifestSchema, TokensSchema, WidgetMetaSchema, type KitManifest } from "./types";

export type Files = Record<string, Buffer>;

const MAX_FILES = 2000;
const MAX_BYTES = 50 * 1024 * 1024;

/** A safe relative path inside a kit, or a 422. */
export function safePath(rel: string): string {
  const clean = rel.replace(/\\/g, "/").replace(/^\.\//, "");
  if (!clean || clean.startsWith("/") || clean.split("/").some((p) => p === ".." || p === "")) {
    throw new HttpError(422, `"${rel}" is not a valid path inside a kit.`);
  }
  return clean;
}

export const versionDir = (storageDir: string, kitId: string, version: number) => path.join(storageDir, "kits", kitId, String(version));

export function writeVersion(storageDir: string, kitId: string, version: number, files: Files): string {
  const dir = versionDir(storageDir, kitId, version);
  for (const [rel, body] of Object.entries(files)) {
    const full = path.join(dir, safePath(rel));
    mkdirSync(path.dirname(full), { recursive: true });
    writeFileSync(full, body);
  }
  mkdirSync(dir, { recursive: true });
  return dir;
}

export function readAll(dir: string): Files {
  const out: Files = {};
  if (!existsSync(dir)) return out;
  const walk = (sub: string) => {
    for (const name of readdirSync(path.join(dir, sub))) {
      const rel = sub ? `${sub}/${name}` : name;
      if (statSync(path.join(dir, rel)).isDirectory()) walk(rel);
      else out[rel] = readFileSync(path.join(dir, rel));
    }
  };
  walk("");
  return out;
}

export function readFile(dir: string, rel: string): Buffer {
  const full = path.join(dir, safePath(rel));
  if (!existsSync(full)) throw new HttpError(404, "That file isn't in the kit.");
  return readFileSync(full);
}

export async function unzip(base64: string): Promise<Files> {
  if (base64.length > Math.ceil((MAX_BYTES * 4) / 3) + 1024) throw new HttpError(422, "The kit is bigger than 50 MB.");
  let zip: JSZip;
  try {
    zip = await JSZip.loadAsync(Buffer.from(base64, "base64"));
  } catch {
    throw new HttpError(422, "That file is not a zip.");
  }
  const names = Object.keys(zip.files).filter((n) => !zip.files[n].dir);
  if (names.length > MAX_FILES) throw new HttpError(422, `A kit can hold at most ${MAX_FILES} files.`);
  // A zip made by zipping the kit folder itself has one top folder: drop it.
  const top = names.every((n) => n.includes("/")) && new Set(names.map((n) => n.split("/")[0])).size === 1 ? names[0].split("/")[0] + "/" : "";
  // Sizes from the zip's own directory, before anything is unpacked: a small zip can unpack to gigabytes.
  const declared = names.reduce((n, name) => n + Number((zip.files[name] as unknown as { _data?: { uncompressedSize?: number } })._data?.uncompressedSize ?? 0), 0);
  if (declared > MAX_BYTES) throw new HttpError(422, "The kit is bigger than 50 MB.");
  const out: Files = {};
  let total = 0;
  for (const name of names) {
    // JSZip already folds "../" names; check the raw name too so nothing escapes.
    const raw = (zip.files[name] as unknown as { unsafeOriginalName?: string }).unsafeOriginalName ?? name;
    safePath(raw.startsWith(top) ? raw.slice(top.length) : raw);
    const rel = safePath(name.slice(top.length));
    if (rel.split("/").some((p) => p.startsWith("__MACOSX") || p === ".DS_Store")) continue;
    out[rel] = await zip.files[name].async("nodebuffer");
    total += out[rel].length;
    if (total > MAX_BYTES) throw new HttpError(422, "The kit is bigger than 50 MB.");
  }
  return out;
}

export async function zipFiles(files: Files): Promise<Buffer> {
  const zip = new JSZip();
  for (const [rel, body] of Object.entries(files).sort()) zip.file(rel, body);
  return zip.generateAsync({ type: "nodebuffer" });
}

function json(files: Files, rel: string): unknown {
  try {
    return JSON.parse(files[rel].toString("utf8"));
  } catch {
    throw new HttpError(422, `${rel} is not valid JSON.`);
  }
}

const zodMsg = (rel: string, e: { issues: { path: PropertyKey[]; message: string }[] }) =>
  `${rel}: ` + e.issues.slice(0, 3).map((i) => `${i.path.join(".") || "file"} ${i.message}`).join("; ");

/** rules.md lines like "R1 text" or "- R2: text (from: NjAlertBox)". */
export function parseRules(md: string): KitManifest["rules"] {
  const out: KitManifest["rules"] = [];
  for (const line of md.split(/\r?\n/)) {
    const m = /^\s*(?:[-*]\s*)?(R\d+)[.:)]?\s+(.+?)\s*(?:\(from:\s*([^)]*)\))?\s*$/.exec(line);
    if (m) out.push({ id: m[1], text: m[2], from: m[3] ?? "" });
  }
  return out;
}

export interface KitInfo {
  name: string;
  layer: "shared" | "module" | "app";
  app: string;
  module: string;
  description: string;
  parents: string[];
}

/** Reads kit.json, tokens.json, rules.md, widgets/, patterns/ and fonts/ into a manifest. */
export function manifestFromFiles(files: Files, id = "", version = 1): { info: KitInfo; manifest: KitManifest } {
  if (!files["kit.json"]) throw new HttpError(422, "kit.json is missing.");
  if (!files["tokens.json"]) throw new HttpError(422, "tokens.json is missing.");
  const k = json(files, "kit.json") as Record<string, unknown>;
  const info: KitInfo = {
    name: String(k.name ?? "").trim(),
    layer: (["shared", "module", "app"].includes(String(k.layer)) ? k.layer : "app") as KitInfo["layer"],
    app: String(k.app ?? ""),
    module: String(k.module ?? ""),
    description: String(k.description ?? ""),
    parents: Array.isArray(k.parents) ? k.parents.map(String) : [],
  };
  if (!info.name) throw new HttpError(422, "kit.json needs a name.");
  const tokens = TokensSchema.safeParse(json(files, "tokens.json"));
  if (!tokens.success) throw new HttpError(422, zodMsg("tokens.json", tokens.error));

  const widgets: KitManifest["widgets"] = [];
  for (const rel of Object.keys(files).filter((f) => /^widgets\/[^/]+\/meta\.json$/.test(f)).sort()) {
    const folder = rel.split("/")[1];
    const w = WidgetMetaSchema.safeParse({ name: folder, layer: info.layer, ...(json(files, rel) as object) });
    if (!w.success) throw new HttpError(422, zodMsg(rel, w.error));
    widgets.push({ ...w.data, layer: info.layer, source: w.data.source || (files[`widgets/${folder}/widget.dart`] ? `widgets/${folder}/widget.dart` : "") });
  }

  const patterns: KitManifest["patterns"] = [];
  const patternNames = [...new Set(Object.keys(files).filter((f) => f.startsWith("patterns/")).map((f) => f.split("/")[1]))].sort();
  for (const name of patternNames) {
    const html = files[`patterns/${name}/pattern.html`]?.toString("utf8") ?? "";
    const shot = Object.keys(files).find((f) => f.startsWith(`patterns/${name}/`) && /\.(png|jpe?g|webp)$/i.test(f));
    patterns.push({
      name,
      description: (files[`patterns/${name}/pattern.md`]?.toString("utf8") ?? "").trim().split(/\r?\n/)[0] ?? "",
      widgets: [...new Set([...html.matchAll(/data-nj-widget\s*=\s*["']([^"']+)/g)].map((m) => m[1]))],
      ...(shot ? { screenshot: shot } : {}),
    });
  }

  const fonts: KitManifest["fonts"] = [];
  for (const rel of Object.keys(files).filter((f) => /^fonts\/[^/]+\.(woff2?|ttf|otf)$/i.test(f)).sort()) {
    const m = /^fonts\/(.+?)(?:-(\d{3}))?\.\w+$/.exec(rel)!;
    fonts.push({ family: m[1].replace(/[_]/g, " "), weight: Number(m[2] ?? 400), file: rel });
  }

  const manifest = KitManifestSchema.parse({
    id,
    name: info.name,
    version,
    layer: info.layer,
    ...(info.app ? { app: info.app } : {}),
    ...(info.module ? { module: info.module } : {}),
    tokens: tokens.data,
    widgets,
    rules: files["rules.md"] ? parseRules(files["rules.md"].toString("utf8")) : [],
    patterns,
    fonts,
  });
  return { info, manifest };
}
