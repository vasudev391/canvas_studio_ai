/** Combines kit layers into the one kit a chat follows: app over module over shared. */
import { LAYERS, type KitManifest, type Layer, type ResolvedKit } from "./types";

/** Later items replace earlier ones with the same key. */
function mergeBy<T>(lists: { layer: Layer; items: T[] }[], key: (t: T) => string): (T & { from: Layer })[] {
  const out = new Map<string, T & { from: Layer }>();
  for (const { layer, items } of lists) for (const item of items) out.set(key(item), { ...item, from: layer });
  return [...out.values()];
}

const union = (lists: number[][]) => [...new Set(lists.flat())].sort((a, b) => a - b);

export function resolveKit(layers: KitManifest[]): ResolvedKit {
  // Stable order: shared first, app last, so nearer layers win.
  const sorted = [...layers].sort((a, b) => LAYERS.indexOf(a.layer) - LAYERS.indexOf(b.layer) || a.id.localeCompare(b.id));
  const each = <T>(pick: (k: KitManifest) => T[]) => sorted.map((k) => ({ layer: k.layer, items: pick(k) }));
  const widgets = new Map<string, KitManifest["widgets"][number]>();
  for (const k of sorted) for (const w of k.widgets) widgets.set(w.name, { ...w, layer: k.layer });
  // Every layer keeps its own rules: each numbers them from R1, so a repeated id gets its layer added.
  const rules = new Map<string, KitManifest["rules"][number]>();
  const ids = new Set<string>();
  for (const k of sorted)
    for (const r of k.rules) {
      const id = ids.has(r.id) ? `${r.id} (${k.layer}${k.layer === "shared" ? "" : ` ${k.name}`})` : r.id;
      ids.add(id);
      rules.set(`${k.id}:${r.id}`, { ...r, id });
    }
  const patterns = new Map<string, KitManifest["patterns"][number]>();
  for (const k of sorted) for (const p of k.patterns) patterns.set(p.name, p);
  const fonts = new Map<string, KitManifest["fonts"][number]>();
  for (const k of sorted) for (const f of k.fonts) fonts.set(`${f.family}/${f.weight}`, f);
  const top = sorted[sorted.length - 1];
  return {
    name: top?.name ?? "",
    layers: sorted.map((k) => ({ id: k.id, version: k.version, layer: k.layer })),
    tokens: {
      colors: mergeBy(each((k) => k.tokens.colors), (c) => c.name),
      fonts: mergeBy(each((k) => k.tokens.fonts), (f) => f.family),
      type: mergeBy(each((k) => k.tokens.type), (t) => t.name),
      spacing: union(sorted.map((k) => k.tokens.spacing)),
      radius: union(sorted.map((k) => k.tokens.radius)),
      shadows: mergeBy(each((k) => k.tokens.shadows), (s) => s.name),
      borders: mergeBy(each((k) => k.tokens.borders), (b) => b.name),
    },
    widgets: [...widgets.values()],
    rules: [...rules.values()],
    patterns: [...patterns.values()],
    fonts: [...fonts.values()],
  };
}
