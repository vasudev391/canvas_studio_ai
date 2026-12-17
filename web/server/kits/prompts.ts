/**
 * Prompts of the Intermediate. Stage 0 (K1–K4) drafts a kit from Flutter code; the build
 * prompts make one screen with kit values only; the repair prompt sends checker failures back.
 */
import type { ChatMessage } from "../llm/client";
import type { Report } from "./checker";
import type { ScreenScan } from "./screens";
import type { ResolvedKit, Tokens, WidgetMeta } from "./types";

const block = (lang: string, body: string) => "```" + lang + "\n" + body + "\n```";
const MAX_SOURCE = 12000;

// ---------- Stage 0: make the kit from code ----------

export const K1_SYSTEM = `You are reading a Flutter app's design constants: its colour, theme, text-style and constant files, and a draft tokens.json found by a code scan.
Answer ONLY with JSON in the tokens.json shape:
{"colors":[{"name","hex","use"}], "fonts":[{"family","weights":[]}],
 "type":[{"name","size","weight","line_height"}], "spacing":[], "radius":[],
 "shadows":[{"name","css"}], "borders":[{"name","css"}],
 "notes":["anything odd: duplicates, hard-coded values, unused values"]}
Rules: keep only values that appear in the files. Never invent a value.
Give each colour a short "use" from how the code uses it. Convert Flutter values to CSS (Color(0xFF0B4EA2) -> #0B4EA2, BoxShadow -> box-shadow).`;

export function k1Tokens(draft: Tokens, files: { name: string; text: string }[]): ChatMessage[] {
  const relevant = files.filter((f) => /colou?r|theme|style|text|constant|dimen|size|spacing|decoration/i.test(f.name)).slice(0, 12);
  let text = "Draft tokens.json from the code scan:\n" + block("json", JSON.stringify(draft, null, 2));
  for (const f of relevant) text += `\n\n--- ${f.name} ---\n${f.text.slice(0, 6000)}`;
  return [
    { role: "system", content: K1_SYSTEM },
    { role: "user", content: text },
  ];
}

export const K2_SYSTEM = `You are converting one Flutter common widget into an HTML/CSS reference for a UI prototype tool.
Answer with two parts:
1. A \`\`\`json block: {"name","kind","when_to_use","options":{"<param>":["values"]},"required":["params"],"deviations":[]} taken from the constructor and its defaults.
2. A \`\`\`html block: the widget's root element with data-nj-widget="<Name>", one example per option value, with an inline <style> or style attributes using ONLY the allowed colours, fonts, sizes, weights, spacing, radius and shadows.
No external assets, no scripts that change styles. If the widget uses a value that is not allowed, use the nearest allowed value and say which in "deviations".`;

export function k2Widget(tokens: ResolvedKit["tokens"] | Tokens, name: string, source: string): ChatMessage[] {
  return [
    { role: "system", content: K2_SYSTEM },
    { role: "user", content: `Allowed values (use ONLY these):\n${block("json", JSON.stringify(tokens))}\n\nWidget name: ${name}\nWidget source:\n${block("dart", source.slice(0, MAX_SOURCE))}` },
  ];
}

export const K4_SYSTEM = `You are reading one screen of a Flutter app for a UI prototype tool.
Answer ONLY with JSON:
{"screen":"<ClassName>","purpose":"one line",
 "structure":["AppBar: NjAppBar(title, back)","Filter: NjSearchBar + NjChipRow","Body: list of NjPolicyCard","Bottom: NjPrimaryButton full width"],
 "dialogs":["NjConfirmDialog on delete"],"states":["empty: NjEmptyState","loading: NjLoader"],
 "off_kit":["raw Container with Color(0xFF..)"]}
Use only widget names from the kit or the screen source. Do not guess what you can't see.`;

export function k4Screen(widgetNames: string[], screen: ScreenScan): ChatMessage[] {
  return [
    { role: "system", content: K4_SYSTEM },
    {
      role: "user",
      content:
        `Kit widgets available: ${widgetNames.join(", ") || "(none)"}\n` +
        `Widgets found by scan, in order: ${screen.widgets.join(", ") || "(none)"}\n` +
        `Screen ${screen.name} (${screen.file}):\n${block("dart", screen.source.slice(0, MAX_SOURCE))}`,
    },
  ];
}

export const K3_SYSTEM = `You are writing the design rules of a Flutter app for a UI prototype tool.
Inputs: tokens.json, the widget list (name, kind, when_to_use), the screen patterns found in the code with how often each is used, and app screenshots.
Answer ONLY with JSON:
{"rules":[{"id":"R1","text":"one rule a designer must follow","from":"which widget, file, pattern or screenshot shows it"}],
 "patterns":[{"name":"short-kebab-name","description":"one line","widgets":["names used, in order"],"screenshot":"file or empty"}]}
Write 10-30 rules about: which widget to use for what (buttons, alerts, popups, sheets, forms, lists), layout on phone, headers, empty and error states.
A pattern used on many screens is a rule ("list screens use NjSearchBar then NjPolicyCard"). Only write rules you can point to in the inputs.`;

export function k3Rules(
  tokens: Tokens,
  widgets: Pick<WidgetMeta, "name" | "kind" | "when_to_use">[],
  groups: { widgets: string[]; screens: string[]; count: number }[],
  screenshots: string[],
): ChatMessage[] {
  return [
    { role: "system", content: K3_SYSTEM },
    {
      role: "user",
      content:
        `tokens.json:\n${block("json", JSON.stringify(tokens))}\n\n` +
        `Widgets:\n${widgets.map((w) => `- ${w.name} (${w.kind}): ${w.when_to_use}`).join("\n") || "(none)"}\n\n` +
        `Screen patterns (widget order → screens):\n${groups.map((g) => `- ${g.widgets.join(" → ")} × ${g.count}: ${g.screens.slice(0, 8).join(", ")}`).join("\n") || "(none)"}\n\n` +
        `Screenshots: ${screenshots.join(", ") || "(none)"}`,
    },
  ];
}

// ---------- Repair: send checker failures back ----------

/** The next user turn after an answer that failed the checker. */
export function repairPrompt(report: Report, kit: Pick<ResolvedKit, "tokens">): ChatMessage {
  const fails = report.filter((c) => c.status === "fail").map((c) => `- ${c.check}: ${c.detail}${c.where ? ` (at ${c.where})` : ""}`);
  const t = kit.tokens;
  return {
    role: "user",
    content:
      "These values are not allowed in this kit:\n" +
      fails.join("\n") +
      "\n\nUse only these:\n" +
      `Colours: ${t.colors.map((c) => `${c.name} ${c.hex}`).join(", ") || "(none)"}\n` +
      `Fonts: ${t.fonts.map((f) => `${f.family} (${f.weights.join("/")})`).join(", ") || "(none)"}\n` +
      `Font sizes and weights: ${t.type.map((x) => `${x.name} ${x.size}px/${x.weight}`).join(", ") || "(none)"}\n` +
      `Spacing: ${t.spacing.join(", ")}  Radius: ${t.radius.join(", ")}\n` +
      "Answer again with the full corrected document in the same format, changing nothing else.",
  };
}
