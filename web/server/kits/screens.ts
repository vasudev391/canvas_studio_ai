/**
 * Finds every screen in the monorepo (classes named *Screen / *Page, or used by a route)
 * and lists the kit widgets each one uses, in the order they appear, plus raw colours and
 * text styles written straight into the screen (values that bypass the kit).
 */
import { findPackages, type ScannedFile } from "./monorepo";
import { classSource } from "./scan";

export interface ScreenScan {
  name: string;
  file: string;
  package: string;
  widgets: string[];
  offKit: string[];
  source: string;
}

const CLASS = /class\s+([A-Z]\w*)\s+extends\s+\w+/g;
const ROUTE = /(?:GoRoute|MaterialPageRoute|CupertinoPageRoute|PageRouteBuilder|AutoRoute)\b[\s\S]{0,300}?=>\s*(?:const\s+)?([A-Z]\w+)\s*\(/g;
const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

export function findScreens(files: ScannedFile[], widgetNames: string[]): ScreenScan[] {
  const dart = files.filter((f) => f.name.endsWith(".dart"));
  const routed = new Set<string>();
  for (const f of dart) for (const m of f.text.matchAll(ROUTE)) routed.add(m[1]);
  const pkgOf = new Map<string, string>();
  for (const p of findPackages(files)) for (const f of p.files) pkgOf.set(f.name.replace(/\\/g, "/"), p.name);

  const out: ScreenScan[] = [];
  for (const f of dart) {
    for (const m of f.text.matchAll(CLASS)) {
      const name = m[1];
      if (!(/(Screen|Page)$/.test(name) || routed.has(name)) || widgetNames.includes(name)) continue;
      const source = classSource(f.text, name) + "\n" + classSource(f.text, `_${name}State`);
      const used = widgetNames
        .map((w) => ({ w, at: source.search(new RegExp(`\\b${escape(w)}\\s*\\(`)) }))
        .filter((x) => x.at >= 0)
        .sort((a, b) => a.at - b.at)
        .map((x) => x.w);
      const offKit = source
        .split("\n")
        .filter((l) => /Color\(\s*0x[0-9A-Fa-f]{8}\s*\)|Colors\.\w+|TextStyle\(|fontSize:/.test(l))
        .map((l) => l.trim())
        .slice(0, 20);
      out.push({ name, file: f.name, package: pkgOf.get(f.name.replace(/\\/g, "/")) ?? "", widgets: used, offKit, source });
    }
  }
  return out;
}
