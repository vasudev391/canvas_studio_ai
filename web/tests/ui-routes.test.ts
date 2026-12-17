import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative } from "node:path";
import { describe, expect, it } from "vitest";

/**
 * Static check that every API call the UI makes with a literal path and method
 * (`api("/x", { method: "PUT" })`, `useResource("/x")`) has a route file that exports
 * that method. It caught "Mark official" sending POST to a PUT-only route.
 */
const root = join(__dirname, "..");
const files = (dir: string): string[] =>
  readdirSync(dir).flatMap((f) => {
    const p = join(dir, f);
    if (statSync(p).isDirectory()) return f === "api" && dir.endsWith("app") ? [] : files(p);
    return /\.tsx?$/.test(f) ? [p] : [];
  });

function routeFiles(dir: string): string[] {
  return readdirSync(dir).flatMap((f) => {
    const p = join(dir, f);
    return statSync(p).isDirectory() ? routeFiles(p) : f === "route.ts" ? [p] : [];
  });
}

/** /api path pattern → methods it exports, e.g. "/admin/styles/[styleId]/official" → PUT. */
const table = routeFiles(join(root, "app/api")).map((file) => {
  const path = "/" + relative(join(root, "app/api"), file).replace(/\/?route\.ts$/, "");
  const methods = [...readFileSync(file, "utf8").matchAll(/export const (GET|POST|PUT|PATCH|DELETE)\b/g)].map((m) => m[1]);
  return { segments: path.split("/"), methods };
});

/** A route segment `[id]` takes any value; a UI segment `*` (from `${…}`) could be any route segment. */
const matches = (route: string[], ui: string[]) =>
  route.length === ui.length && route.every((r, i) => r === ui[i] || r.startsWith("[") || ui[i] === "*");

/** Calls in the UI with a literal path: [file, method, path]. A `${…}` part stands for one segment. */
function calls(): [string, string, string][] {
  const out: [string, string, string][] = [];
  for (const file of ["components", "app", "lib"].flatMap((d) => files(join(root, d)))) {
    const src = readFileSync(file, "utf8");
    const where = relative(root, file);
    for (const m of src.matchAll(/\bapi(?:<[^(]*>)?\(\s*([`"])([^`"]+)\1\s*(,\s*\{\s*method:\s*"([A-Z]+)")?/g)) out.push([where, m[4] ?? "GET", m[2]]);
    for (const m of src.matchAll(/\buseResource(?:<[^(]*>)?\(\s*([`"])([^`"]+)\1/g)) out.push([where, "GET", m[2]]);
  }
  return out
    .map(([f, method, path]): [string, string, string] => [f, method, path.split("?")[0].replace(/\$\{[^}]+\}/g, "*")])
    .filter(([, , path]) => path.startsWith("/")); // a path built entirely at run time can't be checked here
}

describe("UI calls match the API routes", () => {
  const found = calls();

  it("finds the UI's calls", () => {
    expect(found.length).toBeGreaterThan(20);
  });

  it.each(found)("%s: %s %s", (_file, method, path) => {
    const routes = table.filter((r) => matches(r.segments, path.split("/")));
    expect(routes.length, `no route for ${path}`).toBeGreaterThan(0);
    expect(routes.flatMap((r) => r.methods)).toContain(method);
  });
});
