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

/** A small Flutter monorepo: shared core_ui, an insurance module, two apps. */
const pubspec = (name: string, deps: string[] = []) =>
  `name: ${name}\ndependencies:\n  flutter:\n    sdk: flutter\n` + deps.map((d) => `  ${d}:\n    path: ../../packages/${d}\n`).join("");

export const MONOREPO = [
  { name: "packages/core_ui/pubspec.yaml", text: pubspec("core_ui") },
  {
    name: "packages/core_ui/lib/theme/colors.dart",
    text: `class NjColors {\n  static const Color primary = Color(0xFF0B4EA2);\n  static const Color surface = Color(0xFFFFFFFF);\n}`,
  },
  {
    name: "packages/core_ui/lib/theme/text.dart",
    text: `class NjText {\n  static const body = TextStyle(fontFamily: 'Inter', fontSize: 14, fontWeight: FontWeight.w500, height: 1.4);\n  static const title = TextStyle(fontSize: 18, fontWeight: FontWeight.w600);\n}`,
  },
  {
    name: "packages/core_ui/lib/widgets/nj_card.dart",
    text: `class NjCard extends StatelessWidget {\n  Widget build(c) => Container(decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), boxShadow: [BoxShadow(color: Color(0x1A000000), blurRadius: 8, offset: Offset(0, 2))]), padding: EdgeInsets.all(16));\n}`,
  },
  { name: "packages/core_ui/lib/widgets/nj_app_bar.dart", text: "class NjAppBar extends StatelessWidget {}" },
  { name: "packages/core_ui/lib/widgets/nj_search_bar.dart", text: "class NjSearchBar extends StatelessWidget {}" },
  { name: "packages/core_ui/lib/widgets/nj_primary_button.dart", text: "class NjPrimaryButton extends StatelessWidget {}" },
  { name: "modules/insurance/pubspec.yaml", text: pubspec("insurance", ["core_ui"]).replace("../../packages/core_ui", "../../packages/core_ui") },
  { name: "modules/insurance/lib/widgets/nj_policy_card.dart", text: "class NjPolicyCard extends StatelessWidget {}" },
  {
    name: "modules/insurance/lib/screens/policy_list_screen.dart",
    text: `class PolicyListScreen extends StatelessWidget {
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: NjAppBar(title: 'Policies'),
      body: Column(children: [
        NjSearchBar(),
        Container(color: Color(0xFFFF0000), child: Text('Promo')),
        ListView(children: [NjPolicyCard(), NjPolicyCard()]),
      ]),
      bottomNavigationBar: NjPrimaryButton(label: 'Add'),
    );
  }
}`,
  },
  { name: "apps/app_a/pubspec.yaml", text: `name: app_a\ndependencies:\n  core_ui:\n    path: ../../packages/core_ui\n  insurance:\n    path: ../../modules/insurance\n` },
  { name: "apps/app_a/lib/main.dart", text: "void main() => runApp(GoRouter(routes: [GoRoute(builder: (c, s) => HomePage())]));" },
  { name: "apps/app_a/lib/home.dart", text: "class HomePage extends StatelessWidget { Widget build(c) => Scaffold(appBar: NjAppBar(), body: NjCard()); }" },
  { name: "apps/app_b/pubspec.yaml", text: `name: app_b\ndependencies:\n  core_ui:\n    path: ../../packages/core_ui\n` },
  { name: "apps/app_b/lib/main.dart", text: "void main() {}" },
];

