/**
 * Reads one layer's Dart files into draft tokens and a widget list: named colours, text
 * styles (size, weight, line height, family), spacing, radius, shadows, and every public
 * widget class with its source. Builds on the older project scan (projects/scan.ts).
 */
import type { ScannedFile } from "./monorepo";
import { emptyTokens, type Tokens, type WidgetMeta } from "./types";

const KINDS: [string, string][] = [
  ["button", "Button"], ["field", "Input"], ["input", "Input"], ["dropdown", "Input"], ["card", "Card"],
  ["appbar", "App bar"], ["app_bar", "App bar"], ["scaffold", "Layout"], ["sheet", "Sheet"], ["dialog", "Dialog"],
  ["alert", "Alert"], ["popup", "Dialog"], ["tile", "List item"], ["tab", "Tabs"], ["nav", "Navigation"],
  ["loader", "Loading"], ["loading", "Loading"], ["checkbox", "Checkbox"], ["radio", "Radio"], ["chip", "Chip"],
  ["search", "Input"], ["empty", "Empty state"], ["screen", "Screen"], ["page", "Screen"],
];
export const kindOf = (name: string) => KINDS.find(([k]) => name.toLowerCase().includes(k))?.[1] ?? "Widget";

const WIDGET_CLASS = /class\s+(\w+)\s+extends\s+(?:StatelessWidget|StatefulWidget|ConsumerWidget|ConsumerStatefulWidget|HookWidget|HookConsumerWidget)\b/g;
const round = (n: number) => Math.round(n * 10) / 10;
const small = (values: number[]) => [...new Set(values.filter((v) => v > 0 && v <= 64).map(round))].sort((a, b) => a - b);
const nums = (re: RegExp, text: string) => [...text.matchAll(re)].map((m) => Number(m[1]));

/** The argument text of every `name(...)` call, with nested brackets kept. */
export function calls(text: string, name: string): string[] {
  const out: string[] = [];
  const re = new RegExp(`\\b${name}\\(`, "g");
  for (const m of text.matchAll(re)) {
    let depth = 1;
    let i = m.index! + m[0].length;
    const start = i;
    for (; i < text.length && depth; i++) {
      if (text[i] === "(") depth++;
      else if (text[i] === ")") depth--;
    }
    out.push(text.slice(start, i - 1));
  }
  return out;
}

/** The text of one class, from `class X` to the next top-level class. */
export function classSource(text: string, name: string): string {
  const start = text.search(new RegExp(`class\\s+${name}\\b`));
  if (start < 0) return "";
  const next = text.slice(start + 6).search(/\nclass\s|\nabstract\s+class\s/);
  return next < 0 ? text.slice(start) : text.slice(start, start + 6 + next);
}

/** Flutter Color(0xAARRGGBB) → CSS. */
export function cssColor(argb: string): string {
  const a = parseInt(argb.slice(0, 2), 16);
  const [r, g, b] = [2, 4, 6].map((i) => parseInt(argb.slice(i, i + 2), 16));
  return a === 255 ? `#${argb.slice(2).toUpperCase()}` : `rgba(${r},${g},${b},${Number((a / 255).toFixed(2))})`;
}

export function scanLayer(files: ScannedFile[]): { tokens: Tokens; widgets: WidgetMeta[]; widgetSources: Record<string, string> } {
  const dart = files.filter((f) => f.name.endsWith(".dart"));
  const all = dart.map((f) => f.text).join("\n");
  const tokens = emptyTokens();

  const named = /(?:static\s+)?(?:const|final)\s+(?:Color\s+)?(\w+)\s*=\s*(?:const\s+)?Color\(\s*0x([0-9A-Fa-f]{8})\s*\)/g;
  const seen = new Set<string>();
  for (const m of all.matchAll(named)) {
    if (seen.has(m[1])) continue;
    seen.add(m[1]);
    tokens.colors.push({ name: m[1], hex: `#${m[2].slice(2).toUpperCase()}`, use: "" });
  }

  // Text styles: each TextStyle(...) with a size becomes a type entry.
  const families = new Set<string>();
  const weights = new Set<number>();
  const typeKeys = new Set<string>();
  const styleArgs = calls(all, "TextStyle");
  const styleNames = [...all.matchAll(/(?:(\w+)\s*=\s*(?:const\s+)?)?\bTextStyle\(/g)].map((m) => m[1]);
  for (const [i, args] of styleArgs.entries()) {
    const m = [null, styleNames[i]] as const;
    const fam = /fontFamily:\s*['"]([^'"]+)/.exec(args)?.[1];
    if (fam) families.add(fam);
    const size = Number(/fontSize:\s*(\d+(?:\.\d+)?)/.exec(args)?.[1] ?? 0);
    const weight = Number(/FontWeight\.w(\d00)/.exec(args)?.[1] ?? (/FontWeight\.bold/.test(args) ? 700 : 400));
    if (!size) continue;
    weights.add(weight);
    const key = `${size}/${weight}`;
    if (typeKeys.has(key)) continue;
    typeKeys.add(key);
    const height = Number(/height:\s*(\d+(?:\.\d+)?)/.exec(args)?.[1] ?? 0);
    const name = m[1] ?? (size >= 22 ? "heading" : size >= 16 ? "title" : size >= 13 ? "body" : "caption") + `-${size}`;
    tokens.type.push({ name, size, weight, line_height: height ? Math.round(size * height) : Math.round(size * 1.4) });
  }
  for (const f of all.matchAll(/fontFamily:\s*['"]([^'"]+)/g)) families.add(f[1]);
  tokens.fonts = [...families].map((family) => ({ family, weights: [...weights].sort((a, b) => a - b) }));
  tokens.type.sort((a, b) => a.size - b.size || a.weight - b.weight);

  tokens.spacing = small([
    ...nums(/EdgeInsets\.(?:all|symmetric|only|fromLTRB)\(\s*(?:\w+:\s*)?(\d+(?:\.\d+)?)/g, all),
    ...nums(/SizedBox\(\s*(?:height|width):\s*(\d+(?:\.\d+)?)/g, all),
  ]);
  tokens.radius = small(nums(/(?:BorderRadius\.circular|Radius\.circular)\(\s*(\d+(?:\.\d+)?)/g, all));

  let n = 0;
  for (const a of calls(all, "BoxShadow")) {
    const color = /Color\(\s*0x([0-9A-Fa-f]{8})\s*\)/.exec(a)?.[1];
    const blur = Number(/blurRadius:\s*(\d+(?:\.\d+)?)/.exec(a)?.[1] ?? 0);
    const spread = Number(/spreadRadius:\s*(\d+(?:\.\d+)?)/.exec(a)?.[1] ?? 0);
    const off = /Offset\(\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*\)/.exec(a);
    const css = `${off?.[1] ?? 0}px ${off?.[2] ?? 0}px ${blur}px${spread ? ` ${spread}px` : ""} ${color ? cssColor(color) : "rgba(0,0,0,0.1)"}`;
    if (!tokens.shadows.some((s) => s.css === css)) tokens.shadows.push({ name: `shadow-${++n}`, css });
  }

  const widgetSources: Record<string, string> = {};
  const widgets: WidgetMeta[] = [];
  for (const f of dart) {
    for (const m of f.text.matchAll(WIDGET_CLASS)) {
      const name = m[1];
      // Screens are not common widgets: *Screen / *Page classes, or files under screens/ or pages/.
      if (name.startsWith("_") || widgetSources[name] || /(Screen|Page)$/.test(name) || /\/(screens|pages|views)\//.test(f.name)) continue;
      // The State class holds the build method of a StatefulWidget.
      widgetSources[name] = classSource(f.text, name) + (classSource(f.text, `_${name}State`) ? "\n" + classSource(f.text, `_${name}State`) : "");
      widgets.push({ name, kind: kindOf(name), when_to_use: "", options: {}, required: [], layer: "shared", source: f.name });
    }
  }
  return { tokens, widgets, widgetSources };
}
