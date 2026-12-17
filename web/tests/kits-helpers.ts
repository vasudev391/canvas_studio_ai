/** Builds kit zips for tests. */
import JSZip from "jszip";
import { expect } from "vitest";
import { bearer, type TestApp } from "./helpers";

export const TOKENS = {
  colors: [
    { name: "primary", hex: "#0B4EA2", use: "buttons, links" },
    { name: "surface", hex: "#FFFFFF", use: "cards" },
    { name: "text", hex: "#1A1A1A", use: "body text" },
  ],
  fonts: [{ family: "Inter", weights: [400, 600] }],
  type: [
    { name: "caption", size: 12, weight: 400, line_height: 16 },
    { name: "body", size: 14, weight: 400, line_height: 20 },
    { name: "title", size: 16, weight: 600, line_height: 22 },
  ],
  spacing: [4, 8, 16],
  radius: [8],
  shadows: [{ name: "card", css: "0px 2px 8px rgba(0,0,0,0.1)" }],
  borders: [],
};

export const BUTTON_HTML = `<button data-nj-widget="NjButton" style="background:#0B4EA2;color:#FFFFFF;font-size:14px;padding:8px 16px;border-radius:8px">Continue</button>`;

export async function kitZip(files: Record<string, string | Buffer>): Promise<string> {
  const zip = new JSZip();
  for (const [name, body] of Object.entries(files)) zip.file(name, body);
  return (await zip.generateAsync({ type: "nodebuffer" })).toString("base64");
}

export function sharedKitFiles(over: Record<string, string | Buffer> = {}): Record<string, string | Buffer> {
  return {
    "kit.json": JSON.stringify({ name: "NJ Core", layer: "shared", description: "Common widgets" }),
    "tokens.json": JSON.stringify(TOKENS),
    "rules.md": "R1 Primary button is full width on phone.\nR2 Errors show in NjAlertBox, never as red text.\n",
    "widgets/NjButton/meta.json": JSON.stringify({ name: "NjButton", kind: "Button", when_to_use: "Main action", options: { type: ["primary", "secondary"] } }),
    "widgets/NjButton/widget.html": BUTTON_HTML,
    "widgets/NjButton/widget.dart": "class NjButton extends StatelessWidget {}",
    "patterns/list-page/pattern.md": "List page with a search bar and cards.",
    "patterns/list-page/pattern.html": `<div data-nj-widget="NjButton"></div>`,
    "fonts/Inter-400.woff2": Buffer.from("fake-font-400"),
    ...over,
  };
}

/** Imports a kit zip and returns its JSON. */
export async function importKit(app: TestApp, token: string, files = sharedKitFiles(), extra: Record<string, unknown> = {}) {
  const r = await app.client.post("/api/kits/import", { zip: await kitZip(files), ...extra }, bearer(token));
  expect(r.status, await r.clone().text()).toBe(200);
  return r.json();
}
