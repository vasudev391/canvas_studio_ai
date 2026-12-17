/** Kit layers: shared → module → app, the nearer layer wins. */
import { describe, expect, it } from "vitest";
import { resolveKit } from "@/server/kits/resolve";
import { KitManifestSchema, emptyTokens, type KitManifest } from "@/server/kits/types";

function kit(id: string, layer: KitManifest["layer"], over: Partial<KitManifest> = {}): KitManifest {
  return { id, name: id, version: 1, layer, tokens: emptyTokens(), widgets: [], rules: [], patterns: [], fonts: [], ...over };
}
const color = (name: string, hex: string) => ({ name, hex, use: "" });
const widget = (name: string, layer: KitManifest["layer"]) => ({ name, kind: "Card", when_to_use: "", options: {}, required: [], layer, source: "" });

const shared = kit("core", "shared", {
  tokens: { ...emptyTokens(), colors: [color("primary", "#0B4EA2"), color("white", "#FFFFFF")], spacing: [4, 8] },
  widgets: [widget("NjCard", "shared"), widget("NjButton", "shared")],
});
const insurance = kit("insurance", "module", { tokens: { ...emptyTokens(), spacing: [8, 16] }, widgets: [widget("NjCard", "module")] });
const appA = kit("app_a", "app", { tokens: { ...emptyTokens(), colors: [color("primary", "#123456")] } });

describe("resolveKit", () => {
  it("lets the app layer override a shared colour", () => {
    const r = resolveKit([shared, insurance, appA]);
    const primary = r.tokens.colors.find((c) => c.name === "primary")!;
    expect(primary.hex).toBe("#123456");
    expect(primary.from).toBe("app");
    expect(r.tokens.colors.find((c) => c.name === "white")!.from).toBe("shared");
  });

  it("lets a module widget override a shared widget", () => {
    const r = resolveKit([shared, insurance, appA]);
    expect(r.widgets.find((w) => w.name === "NjCard")!.layer).toBe("module");
    expect(r.widgets.find((w) => w.name === "NjButton")!.layer).toBe("shared");
  });

  it("unions and sorts number scales", () => {
    expect(resolveKit([shared, insurance]).tokens.spacing).toEqual([4, 8, 16]);
  });

  it("does not depend on input order", () => {
    expect(resolveKit([appA, insurance, shared])).toEqual(resolveKit([shared, insurance, appA]));
  });

  it("lists the layers it was built from", () => {
    expect(resolveKit([shared, appA]).layers).toEqual([
      { id: "core", version: 1, layer: "shared" },
      { id: "app_a", version: 1, layer: "app" },
    ]);
  });
});

describe("KitManifestSchema", () => {
  it("rejects a colour that is not hex", () => {
    const bad = { ...shared, tokens: { ...shared.tokens, colors: [color("x", "blue")] } };
    expect(KitManifestSchema.safeParse(bad).success).toBe(false);
  });
  it("accepts and upper-cases hex", () => {
    const ok = KitManifestSchema.parse({ ...shared, tokens: { ...shared.tokens, colors: [color("x", "#0b4ea2")] } });
    expect(ok.tokens.colors[0].hex).toBe("#0B4EA2");
  });
});

describe("rules across layers (final review #3)", () => {
  it("keeps every layer's rules even when their ids repeat", () => {
    const r = resolveKit([
      kit("core", "shared", { rules: [{ id: "R1", text: "Shared rule", from: "" }] }),
      kit("app", "app", { rules: [{ id: "R1", text: "App rule", from: "" }] }),
    ]);
    expect(r.rules.map((x) => x.text)).toEqual(["Shared rule", "App rule"]);
    expect(new Set(r.rules.map((x) => x.id)).size).toBe(2);
  });
});
