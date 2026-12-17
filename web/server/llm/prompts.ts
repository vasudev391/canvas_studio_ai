/** Prompts and answer parsing, ported word for word from the FastAPI backend. */

export const SYSTEM = `You are NJ Canvas AI, a senior UI designer and front-end developer at NJ Group.
You turn requirements into a single, self-contained HTML prototype of an app screen.

Rules for the HTML:
- Return ONE complete HTML document (<!DOCTYPE html> … </html>) in a \`\`\`html code block.
- Inline all CSS in a <style> tag. No external fonts, scripts, images or CDNs (the network is on-premises).
- Use simple inline SVG for icons and placeholders for images.
- Design for a 360px wide phone first, and make it adapt to tablet and desktop widths.
- Use realistic but clearly sample data (no real client names or personal data).
- Buttons, tabs and dialogs should work with small inline JavaScript where helpful.
- Before the code block, write 1–3 short sentences saying what you built or changed. Nothing after the code block.
`;

export const SRS_SYSTEM = `You read software requirement documents (SRS / BRD) and list the app screens they need.
Answer ONLY with JSON in this shape:
{"summary": "one sentence", "screens": [{"code": "S1", "name": "Screen name", "summary": "fields · buttons · validations · where it goes next", "refs": "requirement ids or section"}], "questions": ["what the document does not say"]}
Use at most 12 screens and 5 questions.`;

export const PLAN_SYSTEM = `You are a senior Flutter UI designer at NJ Group. Do not design yet.
First understand the request: read the user's message, every attached document (SRS / BRD) and every screenshot.
Answer ONLY with JSON in this shape:
{"summary": "2-4 sentences: what the user wants and who it is for",
 "from_images": "what you see in the screenshots: layout, sections, components, colours (empty string if none)",
 "screens": [{"name": "Screen name", "purpose": "what the person does there"}],
 "approach": "2-4 sentences: how you will design it (layout, navigation, components, style)",
 "questions": [{"question": "a question whose answer changes the design", "options": ["short option", "short option"]}]}
Ask 3 to 6 questions about things the request leaves open: platform, navigation, which data to show, empty/error states, branding.
Give each question 2 to 4 short options. Use at most 8 screens. Never invent client names or personal data.`;

/** JSON Schemas for structured outputs: vLLM then only lets the model write JSON of this shape. */
const text = { type: "string" };
export const PLAN_SCHEMA = {
  name: "design_plan",
  schema: {
    type: "object",
    properties: {
      summary: text,
      from_images: text,
      screens: { type: "array", maxItems: 8, items: { type: "object", properties: { name: text, purpose: text }, required: ["name", "purpose"] } },
      approach: text,
      questions: {
        type: "array",
        maxItems: 6,
        items: { type: "object", properties: { question: text, options: { type: "array", maxItems: 4, items: text } }, required: ["question", "options"] },
      },
    },
    required: ["summary", "from_images", "screens", "approach", "questions"],
  },
};
export const SRS_SCHEMA = {
  name: "screen_list",
  schema: {
    type: "object",
    properties: {
      summary: text,
      screens: {
        type: "array",
        maxItems: 12,
        items: { type: "object", properties: { code: text, name: text, summary: text, refs: text }, required: ["code", "name", "summary", "refs"] },
      },
      questions: { type: "array", maxItems: 5, items: text },
    },
    required: ["summary", "screens", "questions"],
  },
};

/** Sent back once when an answer can't be used, so the model can fix it. */
export const JSON_REPAIR = "That answer wasn't valid JSON in the shape asked for. Answer again with only the JSON object, nothing before or after it.";
export const htmlRepair = (problems: string[]) =>
  "Your HTML has these problems:\n" +
  problems.map((p) => `- ${p}`).join("\n") +
  "\nSend the whole corrected HTML document again in one ```html code block, with 1–3 sentences before it saying what you built.";
export const CONTINUE =
  "You stopped before finishing. Continue exactly where you stopped: don't repeat anything, don't start a new code block, and close the code block when the document ends.";

type J = Record<string, unknown>;
const s = (v: unknown, n = 2000) => String(v ?? "").slice(0, n);
const arr = (v: unknown): unknown[] => (Array.isArray(v) ? v : []);
const obj = (v: unknown): v is J => typeof v === "object" && v !== null && !Array.isArray(v);

export interface Plan {
  summary: string;
  from_images: string;
  screens: { name: string; purpose: string }[];
  approach: string;
  questions: { question: string; options: string[] }[];
  status: string;
  answers: string[];
  user_message_id?: string;
}

/** The agreed plan, written into the build request. */
export function planText(plan: Partial<Plan>): string {
  const lines = ["Agreed design plan (follow it):", `Summary: ${plan.summary ?? ""}`];
  if (plan.from_images) lines.push(`From the screenshots: ${plan.from_images}`);
  const screens = arr(plan.screens).filter(obj).map((x) => `${x.name ?? ""} – ${x.purpose ?? ""}`);
  if (screens.length) lines.push("Screens: " + screens.join("; "));
  if (plan.approach) lines.push(`Approach: ${plan.approach}`);
  const answers = arr(plan.answers).map(String);
  const qa = arr(plan.questions)
    .map((q, i) => (obj(q) && i < answers.length && answers[i].trim() ? `- ${q.question ?? ""} → ${answers[i]}` : null))
    .filter((x): x is string => x !== null);
  if (qa.length) lines.push("Answers to your questions:", ...qa);
  return lines.join("\n");
}

/** Keeps only the fields the app shows, with safe types. */
export function cleanPlan(data: J): Plan {
  const questions: Plan["questions"] = [];
  for (const q of arr(data.questions).slice(0, 6)) {
    if (obj(q) && q.question) {
      questions.push({ question: s(q.question, 300), options: arr(q.options).slice(0, 4).filter((o) => String(o).trim()).map((o) => s(o, 80)) });
    } else if (typeof q === "string" && q.trim()) {
      questions.push({ question: s(q, 300), options: [] });
    }
  }
  return {
    summary: s(data.summary),
    from_images: s(data.from_images),
    screens: arr(data.screens).slice(0, 8).filter(obj).map((x) => ({ name: s(x.name, 120), purpose: s(x.purpose, 300) })),
    approach: s(data.approach),
    questions,
    status: "waiting",
    answers: [],
  };
}

export function systemPrompt(profile: J | null | undefined, projectName: string | null | undefined): string {
  const colors = arr(profile?.colors).filter(obj);
  const widgets = arr(profile?.widgets).filter(obj);
  if (!profile || (!colors.length && !widgets.length)) {
    return SYSTEM + "- No reference project is selected: use a clean, neutral, professional style.";
  }
  const lines: string[] = [];
  if (colors.length) lines.push("Colours (use only these): " + colors.map((c) => `${c.name} ${c.hex}`).join(", "));
  if (profile.font_family) lines.push(`Font: ${profile.font_family}`);
  const reuse = widgets.filter((w) => w.reuse ?? true).map((w) => `${w.name} (${w.kind ?? ""})`);
  if (reuse.length) lines.push("Existing widgets to imitate: " + reuse.join(", "));
  const avoid = widgets.filter((w) => !(w.reuse ?? true)).map((w) => String(w.name));
  if (avoid.length) lines.push("Do not use: " + avoid.join(", "));
  return SYSTEM + `Reference project "${projectName}" — follow its design system exactly:\n` + lines.join("\n");
}

export function extractHtml(answer: string): [string | null, string] {
  const fence = /```(?:html)?\s*([\s\S]*?)```/i.exec(answer);
  let html: string | null = fence ? fence[1].trim() : null;
  if (!html || !html.includes("<")) {
    const doc = /(<!DOCTYPE html[\s\S]*<\/html>|<html[\s\S]*<\/html>)/i.exec(answer);
    html = doc ? doc[1].trim() : null;
  }
  if (html && !html.toLowerCase().includes("<html")) {
    html = `<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"></head><body>${html}</body></html>`;
  }
  let note = fence ? answer.replace(fence[0], "") : answer;
  note = note.replace(/<!DOCTYPE html[\s\S]*<\/html>/i, "").trim();
  return [html, note.length > 600 ? note.slice(0, 600) + "…" : note];
}

export function extractJson(answer: string): J | null {
  const start = answer.indexOf("{");
  const end = answer.lastIndexOf("}");
  if (start < 0 || end <= start) return null;
  try {
    const v = JSON.parse(answer.slice(start, end + 1));
    return obj(v) ? v : null;
  } catch {
    return null;
  }
}
