/** The NJ demo kit in samples/: it imports cleanly, and every widget's HTML twin passes its own kit. */
import { readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { checkHtml, reportOk } from "@/server/kits/checker";
import { resolvedFor } from "@/server/kits/service";
import { bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { kitZip } from "./kits-helpers";

const root = path.join(__dirname, "..", "samples", "kits", "nj-demo");
const walk = (dir: string): string[] => readdirSync(dir).flatMap((n) => (statSync(path.join(dir, n)).isDirectory() ? walk(path.join(dir, n)) : [path.join(dir, n)]));
const layer = (name: string) => Object.fromEntries(walk(path.join(root, name)).map((f) => [path.relative(path.join(root, name), f).split(path.sep).join("/"), readFileSync(f)]));

let app: TestApp;
let user: string;
beforeEach(async () => {
  app = await testApp();
  user = await app.token(USER_EMAIL, USER_PW);
});
afterEach(() => app.close());

async function importLayer(name: string) {
  const r = await app.client.post("/api/kits/import", { zip: await kitZip(layer(name)) }, bearer(user));
  expect(r.status, await r.clone().text()).toBe(200);
  return r.json();
}

describe("the NJ demo kit", () => {
  it("imports both layers, the app building on the shared one", async () => {
    const core = await importLayer("core");
    const eva = await importLayer("eva");
    expect(core).toMatchObject({ name: "NJ Demo Core", layer: "shared" });
    expect(eva).toMatchObject({ name: "NJ Demo EVA", layer: "app", parent_ids: [core.id] });
    const kit = await resolvedFor(app.ctx, eva.id, 1);
    expect(kit.widgets).toHaveLength(9);
    expect(kit.rules).toHaveLength(11);
    expect(kit.patterns.map((p) => p.name)).toEqual(["eva-valuation-report", "insurance-desk-policy-report"]);
  });

  it("has widget twins that use only kit values", async () => {
    await importLayer("core");
    const eva = await importLayer("eva");
    const kit = await resolvedFor(app.ctx, eva.id, 1);
    for (const name of ["core", "eva"]) {
      for (const [rel, body] of Object.entries(layer(name)).filter(([f]) => f.endsWith("widget.html"))) {
        const report = checkHtml(body.toString("utf8"), kit, []);
        expect(reportOk(report), `${name}/${rel}: ${JSON.stringify(report.filter((c) => c.status === "fail"))}`).toBe(true);
      }
    }
  });
});
