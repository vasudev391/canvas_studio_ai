/** Reading a Flutter monorepo: packages and their layers, design values, and screens. */
import { describe, expect, it } from "vitest";
import { findPackages } from "@/server/kits/monorepo";
import { scanLayer } from "@/server/kits/scan";
import { findScreens } from "@/server/kits/screens";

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

describe("findPackages", () => {
  it("finds every package with its layer and path dependencies", () => {
    const pkgs = findPackages(MONOREPO);
    expect(pkgs.map((p) => p.name).sort()).toEqual(["app_a", "app_b", "core_ui", "insurance"]);
    const by = Object.fromEntries(pkgs.map((p) => [p.name, p]));
    expect(by.core_ui.role).toBe("shared");
    expect(by.insurance.role).toBe("module");
    expect(by.app_a.role).toBe("app");
    expect(by.app_a.deps.sort()).toEqual(["core_ui", "insurance"]);
    expect(by.core_ui.files.every((f) => f.name.startsWith("packages/core_ui/"))).toBe(true);
  });
});

describe("scanLayer", () => {
  const core = findPackages(MONOREPO).find((p) => p.name === "core_ui")!;
  const scan = scanLayer(core.files);

  it("reads text styles with their weight and line height", () => {
    expect(scan.tokens.type).toContainEqual(expect.objectContaining({ size: 14, weight: 500, line_height: 20 }));
    expect(scan.tokens.type).toContainEqual(expect.objectContaining({ size: 18, weight: 600 }));
    expect(scan.tokens.fonts).toEqual([{ family: "Inter", weights: [500, 600] }]);
  });

  it("reads a text style whose colour comes first", () => {
    const s = scanLayer([{ name: "a.dart", text: "const x = TextStyle(color: Color(0xFF000000), fontSize: 12, fontWeight: FontWeight.w600);" }]);
    expect(s.tokens.type).toEqual([expect.objectContaining({ name: "x", size: 12, weight: 600 })]);
  });

  it("reads colours, spacing, radius and shadows", () => {
    expect(scan.tokens.colors.map((c) => c.hex)).toEqual(["#0B4EA2", "#FFFFFF"]);
    expect(scan.tokens.spacing).toContain(16);
    expect(scan.tokens.radius).toEqual([8]);
    expect(scan.tokens.shadows[0].css).toBe("0px 2px 8px rgba(0,0,0,0.1)");
  });

  it("lists public widgets with their source", () => {
    expect(scan.widgets.map((w) => w.name).sort()).toEqual(["NjAppBar", "NjCard", "NjPrimaryButton", "NjSearchBar"]);
    expect(scan.widgetSources.NjCard).toContain("class NjCard");
  });
});

describe("findScreens", () => {
  const kitWidgets = ["NjAppBar", "NjSearchBar", "NjPolicyCard", "NjPrimaryButton", "NjCard"];

  it("lists each screen's kit widgets in order and its off-kit values", () => {
    const screens = findScreens(MONOREPO, kitWidgets);
    const s = screens.find((x) => x.name === "PolicyListScreen")!;
    expect(s.package).toBe("insurance");
    expect(s.widgets).toEqual(["NjAppBar", "NjSearchBar", "NjPolicyCard", "NjPrimaryButton"]);
    expect(s.offKit.join("\n")).toContain("Color(0xFFFF0000)");
  });

  it("finds a screen through its route even without a Screen/Page name", () => {
    const files = [...MONOREPO, { name: "apps/app_a/lib/dash.dart", text: "class Dashboard extends StatelessWidget { Widget build(c) => NjCard(); }" }];
    files[11] = { name: "apps/app_a/lib/main.dart", text: "GoRoute(builder: (c, s) => Dashboard())" };
    expect(findScreens(files, kitWidgets).map((s) => s.name)).toContain("Dashboard");
  });
});
