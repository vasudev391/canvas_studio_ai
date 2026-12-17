/**
 * Stage 0: drafts kits from a Flutter monorepo. For each package (shared first, apps last):
 * scan → K1 tokens → K2 per widget (checked, ≤2 repairs) → K4 per screen → patterns → K3 rules.
 * Runs in the background; progress and drafted files are kept under STORAGE_DIR/kit-drafts/<id>/.
 * Nothing is usable until a person reviews the draft and publishes it.
 */
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import type { Ctx } from "../context";
import type { User } from "../db/schema";
import { HttpError } from "../errors";
import * as limits from "../limits";
import type { ChatMessage, Usage } from "../llm/client";
import { extractJson } from "../llm/prompts";
import { getProvider, type ProviderRow } from "../llm/providers";
import { checkHtml, reportOk } from "./checker";
import { findPackages, type Package, type ScannedFile } from "./monorepo";
import { k1Tokens, k2Widget, k3Rules, k4Screen, repairPrompt } from "./prompts";
import { resolveKit } from "./resolve";
import { scanLayer } from "./scan";
import { findScreens } from "./screens";
import { createWithFiles } from "./service";
import * as storage from "./storage";
import { TokensSchema, type KitManifest, type Layer, type Tokens, type WidgetMeta } from "./types";

const MAX_SCREENS = 80;
const MAX_REPAIRS = 2;

export interface DraftPackage {
  name: string;
  root: string;
  role: Layer;
  deps: string[];
  files: string[];
  widgets: { name: string; rules_ok: boolean }[];
  screens: { name: string; file: string; widgets: string[]; purpose: string; structure: string[] }[];
  notes: string[];
}
export interface DraftState {
  id: string;
  owner_id: string;
  status: "running" | "ready" | "failed" | "published";
  error: string;
  step: string;
  done: number;
  total: number;
  packages: DraftPackage[];
  kit_ids: string[];
}

const running = new Map<string, Promise<void>>();
/** Who has a draft running: one at a time per person, since each draft makes hundreds of model calls. */
const runningBy = new Map<string, string>();

/** Resolves when a draft has finished (for tests and the publish route). */
export const draftDone = (id: string) => running.get(id) ?? Promise.resolve();

const dirOf = (ctx: Ctx, id: string) => path.join(ctx.settings.STORAGE_DIR, "kit-drafts", storage.safePath(id));
const pkgDir = (ctx: Ctx, id: string, pkg: string) => path.join(dirOf(ctx, id), "pkg", storage.safePath(pkg));
const save = (ctx: Ctx, s: DraftState) => writeFileSync(path.join(dirOf(ctx, s.id), "state.json"), JSON.stringify(s, null, 2));

function load(ctx: Ctx, id: string): DraftState | null {
  const f = path.join(dirOf(ctx, id), "state.json");
  return existsSync(f) ? (JSON.parse(readFileSync(f, "utf8")) as DraftState) : null;
}

export function getDraft(ctx: Ctx, user: Pick<User, "id">, id: string): DraftState {
  if (!/^[\w-]+$/.test(id)) throw new HttpError(404, "That draft wasn't found.");
  const s = load(ctx, id);
  if (!s || s.owner_id !== user.id) throw new HttpError(404, "That draft wasn't found.");
  // Says running but has no job in this process: the server restarted while it ran.
  if (s.status === "running" && !running.has(id)) {
    s.status = "failed";
    s.error = "The draft stopped when the server restarted. Start it again.";
    save(ctx, s);
  }
  return s;
}

export function draftFile(ctx: Ctx, user: Pick<User, "id">, id: string, pkg: string, rel: string): Buffer {
  const s = getDraft(ctx, user, id);
  if (!s.packages.some((p) => p.name === pkg)) throw new HttpError(404, "That package isn't in the draft.");
  return storage.readFile(pkgDir(ctx, id, pkg), rel);
}

function writePkgFile(ctx: Ctx, s: DraftState, p: DraftPackage, rel: string, body: string | Buffer) {
  storage.writeVersion(pkgDir(ctx, s.id, p.name), "", 0, {}); // makes the folder
  const full = path.join(pkgDir(ctx, s.id, p.name), storage.safePath(rel));
  mkdirSync(path.dirname(full), { recursive: true });
  writeFileSync(full, body);
  if (!p.files.includes(rel)) p.files.push(rel);
  p.files.sort();
}

/** Same widget sequence (repeats folded) = same pattern; most used first. */
export function groupPatterns(screens: { name: string; widgets: string[] }[]) {
  const groups = new Map<string, { key: string; widgets: string[]; screens: string[]; count: number }>();
  for (const s of screens) {
    const seq = s.widgets.filter((w, i) => w !== s.widgets[i - 1]);
    if (!seq.length) continue;
    const key = seq.join(">");
    const g = groups.get(key) ?? { key, widgets: seq, screens: [], count: 0 };
    g.screens.push(s.name);
    g.count++;
    groups.set(key, g);
  }
  return [...groups.values()].sort((a, b) => b.count - a.count || a.key.localeCompare(b.key));
}

const fence = (answer: string, lang: string) => new RegExp("```" + lang + "\\s*\\n([\\s\\S]*?)```", "i").exec(answer)?.[1]?.trim() ?? null;

/** Order: shared, then modules, then apps; a package after the packages it uses. */
function ordered(pkgs: Package[]): Package[] {
  const rank: Record<Layer, number> = { shared: 0, module: 1, app: 2 };
  const out: Package[] = [];
  const done = new Set<string>();
  const visit = (p: Package) => {
    if (done.has(p.name)) return;
    done.add(p.name);
    for (const d of p.deps) {
      const dep = pkgs.find((x) => x.name === d);
      if (dep) visit(dep);
    }
    out.push(p);
  };
  for (const p of [...pkgs].sort((a, b) => rank[a.role] - rank[b.role] || a.name.localeCompare(b.name))) visit(p);
  return out;
}

function ancestors(pkgs: Package[], p: Package): Package[] {
  const out: Package[] = [];
  const walk = (x: Package) => {
    for (const d of x.deps) {
      const dep = pkgs.find((y) => y.name === d);
      if (dep && !out.includes(dep)) {
        out.push(dep);
        walk(dep);
      }
    }
  };
  walk(p);
  return out;
}

export async function startDraft(
  ctx: Ctx,
  user: User,
  body: { files: ScannedFile[]; binaries: { name: string; data_url: string }[]; roles: Record<string, Layer>; provider_id?: string | null },
): Promise<{ draft_id: string }> {
  if (runningBy.has(user.id)) throw new HttpError(409, "You already have a draft running. Wait for it to finish, then start another.");
  const provider = await getProvider(ctx, body.provider_id, user);
  const pkgs = findPackages(body.files);
  if (!pkgs.length) throw new HttpError(422, "No pubspec.yaml was found. Choose the monorepo's root folder.");
  for (const p of pkgs) if (body.roles[p.name]) p.role = body.roles[p.name];
  const id = crypto.randomUUID();
  mkdirSync(dirOf(ctx, id), { recursive: true });
  const state: DraftState = {
    id,
    owner_id: user.id,
    status: "running",
    error: "",
    step: "Reading the code",
    done: 0,
    total: 0,
    packages: pkgs.map((p) => ({ name: p.name, root: p.root, role: p.role, deps: p.deps, files: [], widgets: [], screens: [], notes: [] })),
    kit_ids: [],
  };
  save(ctx, state);
  runningBy.set(user.id, id);
  const job = run(ctx, user, provider, state, pkgs, body.binaries).finally(() => {
    running.delete(id);
    runningBy.delete(user.id);
  });
  running.set(id, job);
  return { draft_id: id };
}

async function run(ctx: Ctx, user: User, provider: ProviderRow, s: DraftState, pkgs: Package[], binaries: { name: string; data_url: string }[]) {
  const ask = async (msgs: ChatMessage[], task: "plan" | "build"): Promise<string> => {
    const start = performance.now();
    let answer: string, usage: Usage;
    try {
      [answer, usage] = await ctx.llm(provider, [...msgs], { task });
    } catch (e) {
      await limits.record(ctx, user, { kind: "kit-draft", provider_id: provider.id, model: provider.model, success: false, error: String(e), seconds: (performance.now() - start) / 1000 });
      throw e;
    }
    await limits.record(ctx, user, {
      kind: "kit-draft",
      provider_id: provider.id,
      model: provider.model,
      success: true,
      prompt_tokens: Number(usage.prompt_tokens ?? 0),
      completion_tokens: Number(usage.completion_tokens ?? 0),
      seconds: (performance.now() - start) / 1000,
    });
    s.done++;
    save(ctx, s);
    return answer;
  };

  const scans = new Map(pkgs.map((p) => [p.name, scanLayer(p.files)]));
  const allWidgetNames = (p: Package) => [p, ...ancestors(pkgs, p)].flatMap((x) => scans.get(x.name)!.widgets.map((w) => w.name));
  const screensOf = new Map(pkgs.map((p) => [p.name, findScreens(p.files, allWidgetNames(p)).slice(0, MAX_SCREENS)]));
  s.total = pkgs.reduce((n, p) => n + 2 + scans.get(p.name)!.widgets.length + screensOf.get(p.name)!.length, 0);
  save(ctx, s);

  const drafted = new Map<string, KitManifest>();
  const fonts = binaries.filter((b) => b.name.startsWith("fonts/"));
  const shots = binaries.filter((b) => !b.name.startsWith("fonts/") && /\.(png|jpe?g|webp)$/i.test(b.name));
  const bytes = (d: string) => Buffer.from(d.split(",", 2)[1] ?? "", "base64");

  try {
    for (const p of ordered(pkgs)) {
      const dp = s.packages.find((x) => x.name === p.name)!;
      const scan = scans.get(p.name)!;
      const parents = ancestors(pkgs, p).map((a) => drafted.get(a.name)).filter((m): m is KitManifest => Boolean(m));

      // K1: tokens. Colours the model returns must appear in the code; otherwise the scan's value stands.
      s.step = `${p.name}: tokens`;
      const code = p.files.map((f) => f.text).join("\n").toUpperCase();
      let tokens: Tokens = scan.tokens;
      const k1 = TokensSchema.safeParse(extractJson(await ask(k1Tokens(scan.tokens, p.files), "plan")) ?? {});
      if (k1.success) {
        const invented = k1.data.colors.filter((c) => !code.includes(c.hex.slice(1)));
        if (invented.length) dp.notes.push(`Dropped colours not found in the code: ${invented.map((c) => c.hex).join(", ")}`);
        tokens = { ...k1.data, colors: k1.data.colors.filter((c) => code.includes(c.hex.slice(1))) };
        const notes = (extractJson(JSON.stringify(k1.data)) as { notes?: string[] } | null)?.notes;
        if (Array.isArray(notes)) dp.notes.push(...notes.map(String));
      } else {
        dp.notes.push("The model's tokens were not valid; the code scan's values are used.");
      }
      if (fonts.length && (p.role === "shared" || !pkgs.some((x) => x.role === "shared"))) {
        for (const f of fonts) writePkgFile(ctx, s, dp, storage.safePath(f.name), bytes(f.data_url));
      }
      if (shots.length && p.role === "app") for (const f of shots) writePkgFile(ctx, s, dp, `screenshots/${path.posix.basename(f.name)}`, bytes(f.data_url));
      writePkgFile(ctx, s, dp, "tokens.json", JSON.stringify(tokens, null, 2));
      const own: KitManifest = { id: p.name, name: p.name, version: 1, layer: p.role, tokens, widgets: [], rules: [], patterns: [], fonts: [] };
      const checkKit = resolveKit([...parents, own]);

      // K2: one call per widget, each HTML checked against the tokens.
      const widgetMetas: WidgetMeta[] = [];
      for (const w of scan.widgets) {
        s.step = `${p.name}: widget ${w.name}`;
        const msgs = k2Widget(checkKit.tokens, w.name, scan.widgetSources[w.name] ?? "");
        let answer = await ask(msgs, "build");
        let html = fence(answer, "html") ?? "";
        let report = checkHtml(html, checkKit, []);
        for (let i = 0; i < MAX_REPAIRS && !reportOk(report); i++) {
          msgs.push({ role: "assistant", content: answer }, repairPrompt(report, checkKit));
          answer = await ask(msgs, "build");
          html = fence(answer, "html") ?? html;
          report = checkHtml(html, checkKit, []);
        }
        const meta = { ...w, ...(extractJson(fence(answer, "json") ?? "") ?? {}), name: w.name, layer: p.role, source: `widgets/${w.name}/widget.dart` } as WidgetMeta;
        widgetMetas.push(meta);
        writePkgFile(ctx, s, dp, `widgets/${w.name}/meta.json`, JSON.stringify(meta, null, 2));
        writePkgFile(ctx, s, dp, `widgets/${w.name}/widget.html`, html);
        writePkgFile(ctx, s, dp, `widgets/${w.name}/widget.dart`, scan.widgetSources[w.name] ?? "");
        if (!reportOk(report)) writePkgFile(ctx, s, dp, `widgets/${w.name}/report.json`, JSON.stringify(report, null, 2));
        dp.widgets.push({ name: w.name, rules_ok: reportOk(report) });
        save(ctx, s);
      }

      // K4: one call per screen.
      const visible = [...parents.flatMap((m) => m.widgets.map((x) => x.name)), ...widgetMetas.map((x) => x.name)];
      for (const sc of screensOf.get(p.name)!) {
        s.step = `${p.name}: screen ${sc.name}`;
        const data = extractJson(await ask(k4Screen(visible, sc), "build")) ?? {};
        const shot = { name: sc.name, file: sc.file, widgets: sc.widgets, purpose: String(data.purpose ?? ""), structure: Array.isArray(data.structure) ? data.structure.map(String) : [] };
        dp.screens.push(shot);
        writePkgFile(ctx, s, dp, `screens/${sc.name}.json`, JSON.stringify({ ...data, ...shot, off_kit: sc.offKit }, null, 2));
      }

      // K3: rules and patterns from everything above.
      s.step = `${p.name}: rules`;
      const groups = groupPatterns(dp.screens);
      const k3 = extractJson(await ask(k3Rules(tokens, widgetMetas, groups, shots.map((x) => x.name)), "plan")) ?? {};
      const rules = (Array.isArray(k3.rules) ? k3.rules : []) as { id?: string; text?: string; from?: string }[];
      writePkgFile(ctx, s, dp, "rules.md", rules.map((r, i) => `${r.id ?? `R${i + 1}`} ${r.text ?? ""}${r.from ? ` (from: ${r.from})` : ""}`).join("\n") + "\n");
      const htmlOf = (name: string) => {
        for (const dir of [pkgDir(ctx, s.id, p.name), ...ancestors(pkgs, p).map((a) => pkgDir(ctx, s.id, a.name))]) {
          const f = path.join(dir, "widgets", name, "widget.html");
          if (existsSync(f)) return readFileSync(f, "utf8");
        }
        return `<div data-nj-widget="${name}"></div>`;
      };
      const patterns = (Array.isArray(k3.patterns) ? k3.patterns : []) as { name?: string; description?: string; widgets?: string[] }[];
      for (const pt of patterns) {
        const name = String(pt.name ?? "").toLowerCase().replace(/[^a-z0-9-]+/g, "-").replace(/^-|-$/g, "");
        if (!name) continue;
        const widgets = (pt.widgets ?? []).map(String).filter((w) => visible.includes(w));
        const used = groups.find((g) => g.widgets.join() === widgets.join());
        writePkgFile(ctx, s, dp, `patterns/${name}/pattern.md`, `${pt.description ?? ""}\n${used ? `\nUsed on: ${used.screens.join(", ")}\n` : ""}`);
        writePkgFile(ctx, s, dp, `patterns/${name}/pattern.html`, widgets.map(htmlOf).join("\n"));
      }

      const parentsNames = p.deps.filter((d) => pkgs.some((x) => x.name === d));
      writePkgFile(ctx, s, dp, "kit.json", JSON.stringify({ name: p.name, layer: p.role, ...(p.role === "app" ? { app: p.name } : {}), ...(p.role === "module" ? { module: p.name } : {}), parents: parentsNames }, null, 2));
      drafted.set(p.name, storage.manifestFromFiles(storage.readAll(pkgDir(ctx, s.id, p.name)), p.name, 1).manifest);
      save(ctx, s);
    }
    s.status = "ready";
    s.step = "Ready for review";
  } catch (e) {
    s.status = "failed";
    s.error = e instanceof Error ? e.message : String(e);
  }
  save(ctx, s);
}

/** Publishes the reviewed draft: one kit per included package, layers linked by their deps. */
export async function publishDraft(
  ctx: Ctx,
  user: User,
  id: string,
  body: { packages: { name: string; include?: boolean; role?: Layer | null; files?: Record<string, string> }[]; visibility: string },
  ip = "",
) {
  await draftDone(id);
  const s = getDraft(ctx, user, id);
  if (s.status !== "ready") throw new HttpError(409, s.status === "published" ? "This draft was already published." : "The draft isn't ready yet.");
  const choice = new Map(body.packages.map((p) => [p.name, p]));
  const included = s.packages.filter((p) => choice.get(p.name)?.include !== false);
  const asPkg = included.map((p) => ({ name: p.name, root: p.root, role: choice.get(p.name)?.role ?? p.role, deps: p.deps, files: [] }));
  const ids = new Map<string, string>();
  const made = [];
  for (const p of ordered(asPkg)) {
    const files = storage.readAll(pkgDir(ctx, id, p.name));
    for (const [rel, text] of Object.entries(choice.get(p.name)?.files ?? {})) files[storage.safePath(rel)] = Buffer.from(text, "utf8");
    const kitJson = JSON.parse(files["kit.json"]?.toString("utf8") ?? "{}");
    files["kit.json"] = Buffer.from(JSON.stringify({ ...kitJson, layer: p.role }, null, 2));
    for (const rel of Object.keys(files)) if (/^widgets\/[^/]+\/report\.json$/.test(rel) || rel.startsWith("screens/")) delete files[rel];
    const { info } = storage.manifestFromFiles(files);
    const parents = p.deps.map((d) => ids.get(d)).filter((x): x is string => Boolean(x));
    const kit = await createWithFiles(ctx, user, info, files, body.visibility, ip, parents);
    ids.set(p.name, kit.id);
    made.push(kit);
  }
  s.status = "published";
  s.kit_ids = made.map((k) => k.id);
  save(ctx, s);
  return { kits: made };
}

