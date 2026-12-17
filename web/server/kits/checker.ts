/**
 * The rule checker. Reads a generated page and reports every colour, font, size, weight,
 * widget, outside file and style-writing script that is not in the kit. Pure code, no model.
 * Colours, fonts, sizes and weights fail; spacing and radius only warn.
 */
import { declarations, scriptBlocks, styleBlocks, type Declaration } from "./css";
import type { ResolvedKit } from "./types";

export type CheckName =
  | "colours"
  | "font-family"
  | "font-size"
  | "font-weight"
  | "spacing"
  | "radius"
  | "widgets"
  | "external"
  | "scripts"
  | "document"
  | "rules";
export interface Check {
  check: CheckName;
  status: "pass" | "fail" | "warn";
  detail: string;
  where: string;
}
export type Report = Check[];

export const reportOk = (report: Report) => !report.some((c) => c.status === "fail");

// ---------- colours ----------

/** CSS named colours (a word here in a colour property is a colour the kit didn't define). */
const NAMED = new Set(
  (
    "aliceblue antiquewhite aqua aquamarine azure beige bisque black blanchedalmond blue blueviolet brown burlywood " +
    "cadetblue chartreuse chocolate coral cornflowerblue cornsilk crimson cyan darkblue darkcyan darkgoldenrod darkgray " +
    "darkgreen darkgrey darkkhaki darkmagenta darkolivegreen darkorange darkorchid darkred darksalmon darkseagreen " +
    "darkslateblue darkslategray darkslategrey darkturquoise darkviolet deeppink deepskyblue dimgray dimgrey dodgerblue " +
    "firebrick floralwhite forestgreen fuchsia gainsboro ghostwhite gold goldenrod gray green greenyellow grey honeydew " +
    "hotpink indianred indigo ivory khaki lavender lavenderblush lawngreen lemonchiffon lightblue lightcoral lightcyan " +
    "lightgoldenrodyellow lightgray lightgreen lightgrey lightpink lightsalmon lightseagreen lightskyblue lightslategray " +
    "lightslategrey lightsteelblue lightyellow lime limegreen linen magenta maroon mediumaquamarine mediumblue " +
    "mediumorchid mediumpurple mediumseagreen mediumslateblue mediumspringgreen mediumturquoise mediumvioletred " +
    "midnightblue mintcream mistyrose moccasin navajowhite navy oldlace olive olivedrab orange orangered orchid " +
    "palegoldenrod palegreen paleturquoise palevioletred papayawhip peachpuff peru pink plum powderblue purple " +
    "rebeccapurple red rosybrown royalblue saddlebrown salmon sandybrown seagreen seashell sienna silver skyblue " +
    "slateblue slategray slategrey snow springgreen steelblue tan teal thistle tomato turquoise violet wheat white " +
    "whitesmoke yellow yellowgreen"
  ).split(" "),
);

const hex2 = (n: number) => Math.max(0, Math.min(255, Math.round(n))).toString(16).padStart(2, "0").toUpperCase();
const channel = (v: string) => (v.trim().endsWith("%") ? (parseFloat(v) * 255) / 100 : parseFloat(v));

function hslToHex(h: number, s: number, l: number): string {
  s /= 100;
  l /= 100;
  const k = (n: number) => (n + h / 30) % 12;
  const a = s * Math.min(l, 1 - l);
  const f = (n: number) => l - a * Math.max(-1, Math.min(k(n) - 3, Math.min(9 - k(n), 1)));
  return `#${hex2(f(0) * 255)}${hex2(f(8) * 255)}${hex2(f(4) * 255)}`;
}

/** Colours written in a CSS value, as #RRGGBB (alpha dropped: alpha variants are allowed). */
export function colorsIn(value: string, colourProp: boolean): { raw: string; hex: string }[] {
  const out: { raw: string; hex: string }[] = [];
  // url(#gradient) points at an element, it is not a colour.
  value = value.replace(/url\([^)]*\)/gi, "url()");
  for (const m of value.matchAll(/(?<![\w-])(oklch|oklab|hwb|lab|lch|color)\(([^)]*)\)/gi)) out.push({ raw: m[0], hex: m[0] });
  for (const m of value.matchAll(/#([0-9a-fA-F]{3,8})\b/g)) {
    const h = m[1];
    if (![3, 4, 6, 8].includes(h.length)) continue;
    const six = h.length <= 4 ? [...h.slice(0, 3)].map((c) => c + c).join("") : h.slice(0, 6);
    out.push({ raw: m[0], hex: `#${six.toUpperCase()}` });
  }
  for (const m of value.matchAll(/rgba?\(([^)]*)\)/gi)) {
    const [r, g, b] = m[1].split(/[\s,/]+/).filter(Boolean);
    out.push({ raw: m[0], hex: `#${hex2(channel(r))}${hex2(channel(g))}${hex2(channel(b))}` });
  }
  for (const m of value.matchAll(/hsla?\(([^)]*)\)/gi)) {
    const [h, s, l] = m[1].split(/[\s,/]+/).filter(Boolean).map((x) => parseFloat(x));
    out.push({ raw: m[0], hex: hslToHex(h, s, l) });
  }
  if (colourProp) {
    for (const word of value.toLowerCase().match(/\b[a-z]+\b/g) ?? []) if (NAMED.has(word)) out.push({ raw: word, hex: word });
  }
  return out;
}

const COLOUR_PROP =
  /^(color|background|background-color|background-image|border|border-(top|right|bottom|left)(-color)?|border-color|outline|outline-color|fill|stroke|stop-color|flood-color|lighting-color|box-shadow|text-shadow|caret-color|accent-color|text-decoration|text-decoration-color|column-rule|column-rule-color)$/;

function allowedColours(kit: ResolvedKit): Set<string> {
  const set = new Set(kit.tokens.colors.map((c) => c.hex.slice(0, 7).toUpperCase()));
  // Colours inside the kit's own shadows and borders are allowed too.
  for (const t of [...kit.tokens.shadows, ...kit.tokens.borders]) for (const c of colorsIn(t.css, true)) set.add(c.hex);
  return set;
}

// ---------- fonts and sizes ----------

const GENERIC = new Set(["serif", "sans-serif", "monospace", "system-ui", "ui-sans-serif", "ui-serif", "ui-monospace", "cursive", "fantasy", "inherit", "initial", "unset"]);
const KEEP = new Set(["inherit", "initial", "unset", "revert", "normal"]);
const WEIGHT_WORDS: Record<string, number> = { normal: 400, bold: 700 };

const families = (v: string) => v.split(",").map((f) => f.trim().replace(/^["']|["']$/g, "")).filter(Boolean);

/** px value of a size, or null when it isn't px/rem (other units can't be compared). */
function px(v: string): number | null {
  const m = /^(-?\d*\.?\d+)(px|rem)?$/.exec(v.trim());
  if (!m) return null;
  const n = Math.abs(parseFloat(m[1]));
  return m[2] === "rem" ? n * 16 : n;
}

/** Splits the `font:` shorthand into weight, size and family. */
function fontShorthand(v: string): { weight?: string; size?: string; family?: string } {
  const m = /^(.*?)(\d*\.?\d+(?:px|rem|em|%))(?:\/\S+)?\s+(.+)$/.exec(v.trim());
  if (!m) return {};
  const weight = m[1].split(/\s+/).find((w) => /^\d{3}$/.test(w) || w in WEIGHT_WORDS || w === "bolder" || w === "lighter");
  return { weight, size: m[2], family: m[3] };
}

// ---------- report helpers ----------

type Issue = { status: "fail" | "warn"; detail: string; where: string };

function collect(check: CheckName, issues: Issue[], passDetail: string): Check[] {
  if (!issues.length) return [{ check, status: "pass", detail: passDetail, where: "" }];
  const seen = new Set<string>();
  const out: Check[] = [];
  for (const i of issues) {
    const key = `${i.detail}|${i.where}`;
    if (seen.has(key)) continue;
    seen.add(key);
    out.push({ check, ...i });
    if (out.length >= 25) break;
  }
  return out;
}

// ---------- the checks ----------

function colourCheck(decls: Declaration[], kit: ResolvedKit): Check[] {
  const allowed = allowedColours(kit);
  const issues: Issue[] = [];
  for (const d of decls) {
    for (const c of colorsIn(d.value, COLOUR_PROP.test(d.prop))) {
      if (allowed.has(c.hex)) continue;
      const shown = c.hex.startsWith("#") ? c.hex : c.raw;
      issues.push({ status: "fail", detail: `${shown} is not a kit colour (${d.prop}: ${d.value.slice(0, 80)})`, where: d.where });
    }
  }
  return collect("colours", issues, "Every colour is a kit colour.");
}

function fontChecks(decls: Declaration[], kit: ResolvedKit): Check[] {
  const okFamilies = new Set(kit.tokens.fonts.map((f) => f.family.toLowerCase()));
  const okSizes = new Set(kit.tokens.type.map((t) => t.size));
  const okWeights = new Set([...kit.tokens.type.map((t) => t.weight), ...kit.tokens.fonts.flatMap((f) => f.weights)]);
  const fam: Issue[] = [];
  const size: Issue[] = [];
  const weight: Issue[] = [];
  for (const d of decls) {
    let f: string | undefined, s: string | undefined, w: string | undefined;
    if (d.prop === "font-family") f = d.value;
    else if (d.prop === "font-size") s = d.value;
    else if (d.prop === "font-weight") w = d.value;
    else if (d.prop === "font") ({ family: f, size: s, weight: w } = fontShorthand(d.value));
    if (f && okFamilies.size) {
      for (const name of families(f)) {
        if (!okFamilies.has(name.toLowerCase()) && !GENERIC.has(name.toLowerCase())) {
          fam.push({ status: "fail", detail: `Font "${name}" is not a kit font`, where: d.where });
        }
      }
    }
    if (s && okSizes.size && !KEEP.has(s.toLowerCase())) {
      const n = px(s);
      if (n === null || !okSizes.has(n)) size.push({ status: "fail", detail: `Font size ${s} is not a kit size (${[...okSizes].join(", ")}px)`, where: d.where });
    }
    if (w && okWeights.size && !["inherit", "initial", "unset"].includes(w.toLowerCase())) {
      const n = WEIGHT_WORDS[w.toLowerCase()] ?? Number(w);
      if (!okWeights.has(n)) weight.push({ status: "fail", detail: `Font weight ${w} is not a kit weight (${[...okWeights].join(", ")})`, where: d.where });
    }
  }
  const none = (what: string): Check[] => [{ check: "font-family", status: "warn", detail: `The kit defines no ${what}.`, where: "" }];
  return [
    ...(okFamilies.size ? collect("font-family", fam, "Every font is a kit font.") : none("fonts")),
    ...(okSizes.size ? collect("font-size", size, "Every font size is a kit size.") : [{ check: "font-size" as const, status: "warn" as const, detail: "The kit defines no font sizes.", where: "" }]),
    ...(okWeights.size ? collect("font-weight", weight, "Every font weight is a kit weight.") : [{ check: "font-weight" as const, status: "warn" as const, detail: "The kit defines no font weights.", where: "" }]),
  ];
}

function scaleCheck(check: "spacing" | "radius", decls: Declaration[], props: RegExp, allowed: number[]): Check[] {
  if (!allowed.length) return [{ check, status: "pass", detail: `The kit defines no ${check} scale.`, where: "" }];
  const ok = new Set([0, ...allowed]);
  const issues: Issue[] = [];
  for (const d of decls) {
    if (!props.test(d.prop)) continue;
    for (const part of d.value.split(/\s+/)) {
      if (part === "auto" || part === "0" || KEEP.has(part)) continue;
      const n = px(part);
      if (n !== null && !ok.has(n)) issues.push({ status: "warn", detail: `${d.prop}: ${part} is not on the kit ${check} scale (${allowed.join(", ")})`, where: d.where });
    }
  }
  return collect(check, issues, `All ${check} values are on the kit scale.`);
}

function widgetCheck(html: string, kit: ResolvedKit, approvedNew: string[]): Check[] {
  const known = new Set(kit.widgets.map((w) => w.name));
  const issues: Issue[] = [];
  for (const m of html.matchAll(/data-nj-widget\s*=\s*["']([^"']+)["']/g)) {
    if (!known.has(m[1])) issues.push({ status: "fail", detail: `${m[1]} is not a kit widget`, where: `[data-nj-widget="${m[1]}"]` });
  }
  for (const m of html.matchAll(/data-nj-new\s*=\s*["']([^"']+)["']/g)) {
    if (!approvedNew.includes(m[1])) issues.push({ status: "fail", detail: `New widget ${m[1]} was not approved in the screen plan`, where: `[data-nj-new="${m[1]}"]` });
  }
  return collect("widgets", issues, "Every widget is from the kit or approved.");
}

const LOADS = /<(script|link|img|iframe|source|video|audio|embed|object|image|use)\b[^>]*?\s(?:src|href|xlink:href|data|srcset)\s*=\s*["']?\s*((?:https?:)?\/\/[^\s"'>]+)/gi;
const CSS_URL = /(?:@import\s+(?:url\()?|url\()\s*["']?\s*((?:https?:)?\/\/[^\s"')]+)/gi;

function externalCheck(html: string): Check[] {
  const issues: Issue[] = [];
  for (const m of html.matchAll(LOADS)) issues.push({ status: "fail", detail: `Loads ${m[2]} from outside the page`, where: `<${m[1]}>` });
  for (const css of styleBlocks(html)) for (const m of css.matchAll(CSS_URL)) issues.push({ status: "fail", detail: `Loads ${m[1]} from outside the page`, where: "<style>" });
  for (const m of html.matchAll(/\sstyle\s*=\s*"[^"]*url\(\s*["']?((?:https?:)?\/\/[^"')]+)/gi)) issues.push({ status: "fail", detail: `Loads ${m[1]} from outside the page`, where: "style attribute" });
  return collect("external", issues, "Nothing loads from outside the page.");
}

const STYLE_WRITES =
  /\.style\s*(?:\.|\[|=|\))|\.style\s*,|setAttribute\(\s*["'](?:style|fill|stroke|color|bgcolor|stop-color)|cssText|insertRule|\.setProperty\(|style\s*=\s*\\?["']|adoptedStyleSheets|new\s+CSSStyleSheet/;
const NETWORK = /\bfetch\s*\(|XMLHttpRequest|WebSocket|EventSource|sendBeacon|\bimport\s*\(|importScripts|\.src\s*=|location\s*(?:\.href\s*)?=|window\.open\s*\(/;

function scriptCheck(html: string): Check[] {
  const issues: Issue[] = [];
  const code = [...scriptBlocks(html), ...[...html.matchAll(/\son\w+\s*=\s*(?:"([^"]*)"|'([^']*)')/gi)].map((m) => m[1] ?? m[2])];
  for (const js of code) {
    const m = STYLE_WRITES.exec(js);
    if (m) issues.push({ status: "fail", detail: `A script changes styles (${js.slice(Math.max(0, m.index - 20), m.index + 30).trim()}); toggle classes instead`, where: "<script>" });
    const n = NETWORK.exec(js);
    if (n) issues.push({ status: "fail", detail: `A script reaches outside the page (${js.slice(Math.max(0, n.index - 10), n.index + 30).trim()}); prototypes use no network`, where: "<script>" });
  }
  return collect("scripts", issues, "Scripts only toggle classes.");
}

export function checkHtml(html: string, kit: ResolvedKit, approvedNew: string[]): Report {
  const decls = declarations(html);
  return [
    ...colourCheck(decls, kit),
    ...fontChecks(decls, kit),
    ...scaleCheck("spacing", decls, /^(margin|padding)(-(top|right|bottom|left|inline|block)(-(start|end))?)?$|^(gap|row-gap|column-gap)$/, kit.tokens.spacing),
    ...scaleCheck("radius", decls, /^border(-(top|bottom)-(left|right))?-radius$/, kit.tokens.radius),
    ...widgetCheck(html, kit, approvedNew),
    ...externalCheck(html),
    ...scriptCheck(html),
    { check: "rules", status: "pass", detail: "Rules are given to the model; they are not machine-checked.", where: "" },
  ];
}
