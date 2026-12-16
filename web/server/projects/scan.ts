/**
 * Reads a Flutter project's own Dart files (theme, colours, widgets) and builds its
 * design-system profile: named colours, font family and sizes, spacing and radius values,
 * and every public widget class with how often it is used. Ported from the Flutter app.
 */

export interface ScannedFile {
  name: string;
  text: string;
}

const counts = (values: number[]) => [...new Set(values.filter((v) => v > 0 && v <= 64))];
const nums = (re: RegExp, all: string) => [...all.matchAll(re)].map((m) => Math.round(Number(m[1])));

const KINDS: [string, string][] = [
  ["button", "Button"],
  ["field", "Input"],
  ["input", "Input"],
  ["dropdown", "Input"],
  ["card", "Card"],
  ["appbar", "App bar"],
  ["scaffold", "Layout"],
  ["sheet", "Sheet"],
  ["dialog", "Dialog"],
  ["tile", "List item"],
  ["tab", "Tabs"],
  ["nav", "Navigation"],
  ["loader", "Loading"],
  ["loading", "Loading"],
  ["checkbox", "Checkbox"],
  ["radio", "Radio"],
  ["chip", "Chip"],
  ["screen", "Screen"],
  ["page", "Screen"],
];
const kindOf = (name: string) => KINDS.find(([k]) => name.toLowerCase().includes(k))?.[1] ?? "Widget";
const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

export function scanProject(files: ScannedFile[]) {
  const sources = new Map(files.filter((f) => f.name.endsWith(".dart") || f.name.endsWith("pubspec.yaml")).map((f) => [f.name, f.text]));
  const all = [...sources.values()].join("\n");

  const colors = new Map<string, string>();
  const named = /(?:static\s+)?(?:const|final)\s+(?:Color\s+)?(\w+)\s*=\s*(?:const\s+)?Color\(\s*0x([0-9A-Fa-f]{8})\s*\)/g;
  const namedCount = [...all.matchAll(named)].length;
  for (const m of all.matchAll(named)) if (!colors.has(m[1]!)) colors.set(m[1]!, `#${m[2]!.slice(2).toUpperCase()}`);
  const hardCoded = Math.max(0, [...all.matchAll(/Color\(\s*0x[0-9A-Fa-f]{8}\s*\)/g)].length - namedCount);

  const widgets = [...all.matchAll(/class\s+(\w+)\s+extends\s+(StatelessWidget|StatefulWidget|ConsumerWidget|ConsumerStatefulWidget|HookWidget)/g)]
    .map((m) => m[1]!)
    .filter((n) => !n.startsWith("_"))
    .map((name) => ({ name, kind: kindOf(name), uses: [...all.matchAll(new RegExp(`\\b${escape(name)}\\(`, "g"))].length, reuse: true }))
    .sort((a, b) => b.uses - a.uses);

  const font = /fontFamily:\s*'([^']+)'/.exec(all)?.[1] ?? "";
  const sizes = counts(nums(/fontSize:\s*(\d+(?:\.\d+)?)/g, all)).sort((a, b) => b - a);
  const spacing = counts(nums(/EdgeInsets\.(?:all|symmetric|only)\(\s*(?:\w+:\s*)?(\d+(?:\.\d+)?)/g, all)).sort((a, b) => a - b);
  const radii = counts(nums(/BorderRadius\.circular\(\s*(\d+(?:\.\d+)?)/g, all)).sort((a, b) => a - b);

  const pubspec = sources.get("pubspec.yaml") ?? [...sources.entries()].find(([n]) => n.endsWith("pubspec.yaml"))?.[1] ?? "";
  const state =
    all.includes("flutter_riverpod") || pubspec.includes("riverpod")
      ? "Riverpod"
      : all.includes("flutter_bloc") || pubspec.includes("bloc")
        ? "Bloc"
        : all.includes("package:provider") || pubspec.includes("provider:")
          ? "Provider"
          : all.includes("GetX") || pubspec.includes("get:")
            ? "GetX"
            : "—";
  const routing = all.includes("GoRouter") ? "go_router" : all.includes("AutoRoute") ? "auto_route" : all.includes("Navigator.push") ? "Navigator" : "—";

  const profile = {
    colors: [...colors].map(([name, hex]) => ({ name, hex })),
    type: sizes.slice(0, 5).map((s) => ({
      name: s >= 22 ? "heading" : s >= 16 ? "title" : s >= 13 ? "body" : "caption",
      sample: `Sample text ${s}`,
      size: s,
      line_height: Math.round(s * 1.4),
      weight: 400,
    })),
    spacing: spacing.slice(0, 8),
    radii: radii.slice(0, 4),
    font_family: font,
    folders: [...sources.keys()].sort().join("\n"),
    conventions: { State: state, Routing: routing, "Files read": String(sources.size) },
    hard_coded_colours: hardCoded,
    widgets,
    scanned_files: sources.size,
  };
  return { profile, state_management: state === "—" ? "" : state };
}
