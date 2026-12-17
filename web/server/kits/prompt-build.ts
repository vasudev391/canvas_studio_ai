/**
 * Builds the prompt for one kit screen: the rules, all tokens, every widget's description,
 * and reference HTML only for the widgets and patterns this screen uses (to keep it short).
 * If it still doesn't fit the model, it says so instead of cutting anything.
 */
import { HttpError } from "../errors";
import type { ChatMessage } from "../llm/client";
import { KIT_BUILD_SYSTEM } from "./prompts";
import type { NewWidget, ResolvedKit, ScreenPlanItem } from "./types";

/** Characters per token, kept low (HTML packs few characters into a token) so estimates err on the safe side. */
const CHARS_PER_TOKEN = 3;
export const estimateTokens = (text: string) => Math.ceil(text.length / CHARS_PER_TOKEN);
const block = (lang: string, body: string) => "```" + lang + "\n" + body + "\n```";

export interface ScreenPromptArgs {
  kit: ResolvedKit;
  /** Reads a kit file (widget.html, pattern.html); null when missing. */
  readFile: (rel: string) => string | null;
  screen: ScreenPlanItem;
  newWidgets: NewWidget[];
  requirement: string;
  answers: string;
  previousHtml?: string;
  change?: string;
  /** The model's context window in tokens. */
  contextTokens: number;
}

export function buildScreenPrompt(a: ScreenPromptArgs): ChatMessage[] {
  const { kit, screen } = a;
  const tokens = {
    colors: kit.tokens.colors.map(({ name, hex, use }) => ({ name, hex, use })),
    fonts: kit.tokens.fonts.map(({ family, weights }) => ({ family, weights })),
    type: kit.tokens.type.map(({ name, size, weight, line_height }) => ({ name, size, weight, line_height })),
    spacing: kit.tokens.spacing,
    radius: kit.tokens.radius,
    shadows: kit.tokens.shadows.map(({ name, css }) => ({ name, css })),
    borders: kit.tokens.borders.map(({ name, css }) => ({ name, css })),
  };
  const parts: string[] = [];
  parts.push(`Design kit "${kit.name}" (${kit.layers.map((l) => l.layer).join(" + ")}).`);
  parts.push("Tokens (the only allowed values):\n" + block("json", JSON.stringify(tokens)));
  if (kit.rules.length) parts.push("Rules:\n" + kit.rules.map((r) => `${r.id} ${r.text}`).join("\n"));
  parts.push(
    "Kit widgets (only these exist):\n" +
      kit.widgets.map((w) => `- ${w.name} (${w.kind}, ${w.layer} layer)${w.when_to_use ? `: ${w.when_to_use}` : ""}${Object.keys(w.options).length ? ` options ${JSON.stringify(w.options)}` : ""}`).join("\n"),
  );
  for (const name of screen.widgets) {
    const html = a.readFile(`widgets/${name}/widget.html`);
    if (html) parts.push(`Reference HTML of ${name} (copy it exactly):\n` + block("html", html));
  }
  for (const name of screen.patterns) {
    const html = a.readFile(`patterns/${name}/pattern.html`);
    const p = kit.patterns.find((x) => x.name === name);
    if (html) parts.push(`Pattern ${name}${p?.description ? ` – ${p.description}` : ""}:\n` + block("html", html));
  }
  const approved = a.newWidgets.filter((n) => n.status === "approved" && screen.new_widgets.includes(n.name));
  if (approved.length) {
    parts.push(
      "Approved new widgets (build from kit tokens only):\n" +
        approved.map((n) => `- ${n.name} (${n.kind}): ${n.why}. Tokens: ${n.tokens_used.join(", ")}. Root element: data-nj-new="${n.name}"`).join("\n"),
    );
  }
  parts.push(`Requirement:\n${a.requirement}`);
  if (a.answers.trim()) parts.push(`Answers to the design questions:\n${a.answers}`);
  parts.push(
    `Build only the screen: ${screen.name}${screen.purpose ? ` – ${screen.purpose}` : ""}.\n` +
      `Widgets on it, top to bottom: ${screen.widgets.join(", ") || "(choose from the kit)"}${screen.new_widgets.length ? `; new: ${screen.new_widgets.join(", ")}` : ""}.`,
  );
  if (a.previousHtml) {
    parts.push("Current version of this screen (change it as asked, keep the rest):\n" + block("html", a.previousHtml));
    if (a.change) parts.push(`Change request: ${a.change}`);
  } else if (a.change) parts.push(`Also: ${a.change}`);

  const msgs: ChatMessage[] = [
    { role: "system", content: KIT_BUILD_SYSTEM },
    { role: "user", content: parts.join("\n\n") },
  ];
  const used = estimateTokens(KIT_BUILD_SYSTEM + parts.join("\n\n"));
  const limit = Math.floor(a.contextTokens * 0.85);
  if (used > limit) {
    throw new HttpError(
      422,
      `The kit is too big for this model's context (about ${used.toLocaleString("en")} tokens, limit ${a.contextTokens.toLocaleString("en")}). Use fewer widgets on this screen or a model with a bigger context.`,
    );
  }
  return msgs;
}
