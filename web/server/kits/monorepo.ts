/**
 * Finds the packages of a Flutter monorepo from its pubspec.yaml files, which package
 * uses which (path: dependencies), and a first guess at each one's layer:
 * an app has lib/main.dart, a shared package is used by every app, the rest are modules.
 * The person confirms or changes the guesses before the kits are drafted.
 */
import path from "node:path";
import type { Layer } from "./types";

export interface ScannedFile {
  name: string;
  text: string;
}

export interface Package {
  name: string;
  root: string;
  role: Layer;
  deps: string[];
  files: ScannedFile[];
}

const norm = (p: string) => p.replace(/\\/g, "/").replace(/^\.\//, "");

/** Dependency names that point at a local path. */
function pathDeps(pubspec: string): string[] {
  const out: string[] = [];
  const re = /^\s{2}([\w-]+):\s*\n\s{4}path:\s*(\S+)/gm;
  for (const m of pubspec.matchAll(re)) out.push(m[1]);
  return out;
}

export function findPackages(files: ScannedFile[]): Package[] {
  const all = files.map((f) => ({ ...f, name: norm(f.name) }));
  const specs = all.filter((f) => f.name === "pubspec.yaml" || f.name.endsWith("/pubspec.yaml"));
  const pkgs: Package[] = specs.map((s) => {
    const root = path.posix.dirname(s.name) === "." ? "" : path.posix.dirname(s.name);
    const name = /^name:\s*([\w-]+)/m.exec(s.text)?.[1] ?? (path.posix.basename(root) || "app");
    return { name, root, role: "module" as Layer, deps: pathDeps(s.text), files: [] };
  });
  const names = new Set(pkgs.map((p) => p.name));
  for (const p of pkgs) p.deps = p.deps.filter((d) => names.has(d) && d !== p.name);

  // Each file belongs to the deepest package folder that holds it.
  const byDepth = [...pkgs].sort((a, b) => b.root.length - a.root.length);
  for (const f of all) {
    const owner = byDepth.find((p) => p.root === "" || f.name.startsWith(p.root + "/"));
    owner?.files.push(f);
  }

  const isApp = (p: Package) => p.files.some((f) => f.name === `${p.root ? p.root + "/" : ""}lib/main.dart`);
  const apps = pkgs.filter(isApp);
  for (const p of pkgs) {
    if (isApp(p)) p.role = "app";
    else if (apps.length && apps.every((a) => a.deps.includes(p.name))) p.role = "shared";
    else p.role = "module";
  }
  return pkgs.sort((a, b) => a.name.localeCompare(b.name));
}
