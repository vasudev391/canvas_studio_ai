/** The build prompt: only what the screen needs, and never silently cut. */
import { describe, expect, it } from "vitest";
import { HttpError } from "@/server/errors";
import { buildScreenPrompt } from "@/server/kits/prompt-build";
import { repairPrompt } from "@/server/kits/prompts";
import { resolveKit } from "@/server/kits/resolve";
import { emptyTokens } from "@/server/kits/types";
import { TOKENS } from "./kits-helpers";

const w = (name: string) => ({ name, kind: "Widget", when_to_use: `when ${name}`, options: {}, required: [], layer: "shared" as const, source: "" });
const kit = resolveKit([
  {
    id: "k",
    name: "Kit",
    version: 1,
    layer: "shared",
    tokens: { ...emptyTokens(), ...TOKENS },
    widgets: [w("NjButton"), w("NjChart"), w("NjCard")],
    rules: [{ id: "R1", text: "Primary button is full width.", from: "" }],
    patterns: [{ name: "list-page", description: "Cards", widgets: ["NjCard"] }],
    fonts: [],
  },
]);
const read = (rel: string) => `<!-- ${rel} -->`;
const screen = { name: "Policy list", purpose: "See policies", widgets: ["NjButton"], patterns: [], new_widgets: ["DateRange"] };
const args = {
  kit,
  readFile: read,
  screen,
  newWidgets: [{ name: "DateRange", why: "pick dates", kind: "Input", tokens_used: ["primary"], status: "approved" as const }],
  requirement: "Policy list for partners",
  answers: "Platform → Mobile",
  contextTokens: 32000,
};
const all = (msgs: { content: unknown }[]) => msgs.map((m) => String(m.content)).join("\n");

describe("buildScreenPrompt", () => {
  it("includes widget HTML only for widgets on this screen", () => {
    const text = all(buildScreenPrompt(args));
    expect(text).toContain("<!-- widgets/NjButton/widget.html -->");
    expect(text).not.toContain("<!-- widgets/NjChart/widget.html -->");
  });

  it("lists every kit widget, the rules, tokens and approved new widgets", () => {
    const text = all(buildScreenPrompt(args));
    for (const n of ["NjButton", "NjChart", "NjCard"]) expect(text).toContain(n);
    expect(text).toContain("R1 Primary button is full width.");
    expect(text).toContain("#0B4EA2");
    expect(text).toContain('data-nj-new="DateRange"');
    expect(text).toContain("Build only the screen: Policy list");
  });

  it("adds a used pattern's HTML", () => {
    const text = all(buildScreenPrompt({ ...args, screen: { ...screen, patterns: ["list-page"] } }));
    expect(text).toContain("<!-- patterns/list-page/pattern.html -->");
  });

  it("carries the previous version and the change request", () => {
    const text = all(buildScreenPrompt({ ...args, previousHtml: "<html>old</html>", change: "Make the header taller" }));
    expect(text).toContain("<html>old</html>");
    expect(text).toContain("Make the header taller");
  });

  it("refuses, with a clear message, a prompt too big for the model", () => {
    let err: unknown;
    try {
      buildScreenPrompt({ ...args, contextTokens: 500 });
    } catch (e) {
      err = e;
    }
    expect(err).toBeInstanceOf(HttpError);
    expect((err as HttpError).status).toBe(422);
    expect((err as Error).message).toMatch(/^The kit is too big for this model's context/);
  });
});

describe("repairPrompt", () => {
  it("names each failing value and where it is", () => {
    const text = String(repairPrompt([{ check: "colours", status: "fail", detail: "#FF0000 is not a kit colour", where: ".alert" }], kit).content);
    expect(text).toContain("#FF0000");
    expect(text).toContain(".alert");
    expect(text).toContain("primary #0B4EA2");
  });
});

describe("layer names (final review #9)", () => {
  it("names the layer each kit widget comes from", () => {
    const text = buildScreenPrompt(args).map((m) => String(m.content)).join("\n");
    expect(text).toContain("NjButton (Widget, shared layer)");
  });
});
