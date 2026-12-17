/** Kits: zip import/export, versions, visibility, official, and layer resolution. */
import JSZip from "jszip";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { eq } from "drizzle-orm";
import { auditLogs } from "@/server/db/schema";
import { resolvedFor } from "@/server/kits/service";
import { ADMIN_EMAIL, ADMIN_PW, bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";
import { importKit, kitZip, sharedKitFiles } from "./kits-helpers";
import { THIRD, THIRD_PW, third } from "./studio-helpers";

let app: TestApp;
let admin: string;
let user: string;
beforeEach(async () => {
  app = await testApp();
  admin = await app.token(ADMIN_EMAIL, ADMIN_PW, true);
  user = await app.token(USER_EMAIL, USER_PW);
});
afterEach(() => app.close());

describe("import and export", () => {
  it("imports a zip as version 1 and exports the same files", async () => {
    const kit = await importKit(app, user);
    expect(kit.latest_version).toBe(1);
    expect(kit.layer).toBe("shared");
    expect(kit.manifest.widgets.map((w: { name: string }) => w.name)).toEqual(["NjButton"]);
    expect(kit.manifest.rules[1]).toMatchObject({ id: "R2", text: "Errors show in NjAlertBox, never as red text." });
    expect(kit.manifest.patterns[0]).toMatchObject({ name: "list-page", widgets: ["NjButton"] });
    expect(kit.manifest.fonts[0]).toMatchObject({ family: "Inter", weight: 400, file: "fonts/Inter-400.woff2" });

    const r = await app.client.get(`/api/kits/${kit.id}/export`, bearer(user));
    expect(r.status).toBe(200);
    const zip = await JSZip.loadAsync(Buffer.from(await r.arrayBuffer()));
    expect(Object.keys(zip.files).filter((n) => !n.endsWith("/")).sort()).toEqual(Object.keys(sharedKitFiles()).sort());
    expect(await zip.file("widgets/NjButton/widget.html")!.async("string")).toContain("data-nj-widget");
  });

  it("refuses a zip without tokens.json", async () => {
    const files = sharedKitFiles();
    delete files["tokens.json"];
    const r = await app.client.post("/api/kits/import", { zip: await kitZip(files) }, bearer(user));
    expect(r.status).toBe(422);
    expect((await r.json()).detail).toContain("tokens.json is missing");
  });

  it("refuses paths that leave the kit folder", async () => {
    const r = await app.client.post("/api/kits/import", { zip: await kitZip(sharedKitFiles({ "../evil.txt": "x" })) }, bearer(user));
    expect(r.status).toBe(422);
  });

  it("refuses bad tokens", async () => {
    const r = await app.client.post("/api/kits/import", { zip: await kitZip(sharedKitFiles({ "tokens.json": JSON.stringify({ colors: [{ name: "x", hex: "blue" }] }) })) }, bearer(user));
    expect(r.status).toBe(422);
  });
});

describe("versions", () => {
  it("saving makes version 2 and leaves version 1 as it was", async () => {
    const kit = await importKit(app, user);
    const r = await app.client.post(`/api/kits/${kit.id}/versions`, { files: { "rules.md": "R1 Only one rule now." }, remove: [] }, bearer(user));
    expect(r.status, await r.clone().text()).toBe(200);
    const v2 = await r.json();
    expect(v2.latest_version).toBe(2);
    expect(v2.manifest.rules).toHaveLength(1);
    expect(v2.manifest.widgets).toHaveLength(1); // untouched files are carried over

    const v1 = await (await app.client.get(`/api/kits/${kit.id}?version=1`, bearer(user))).json();
    expect(v1.manifest.rules).toHaveLength(2);
    const file = await app.client.get(`/api/kits/${kit.id}/files?path=rules.md&version=1`, bearer(user));
    expect(await file.text()).toContain("R2");
  });

  it("refuses a new version from someone who is not the owner", async () => {
    const kit = await importKit(app, user, sharedKitFiles(), { visibility: "everyone" });
    const r = await app.client.post(`/api/kits/${kit.id}/versions`, { files: { "rules.md": "R1 x" }, remove: [] }, bearer(admin));
    expect(r.status).toBe(404);
  });
});

describe("visibility and official", () => {
  it("hides a private kit from others and shows a shared one", async () => {
    await third(app);
    const other = await app.token(THIRD, THIRD_PW);
    const priv = await importKit(app, user);
    expect((await app.client.get(`/api/kits/${priv.id}`, bearer(other))).status).toBe(404);
    const pub = await importKit(app, user, sharedKitFiles(), { visibility: "everyone" });
    const list = await (await app.client.get("/api/kits", bearer(other))).json();
    expect(list.kits.map((k: { id: string }) => k.id)).toEqual([pub.id]);
  });

  it("lets admins mark only shared kits official, and audits it", async () => {
    const priv = await importKit(app, user);
    expect((await app.client.put(`/api/admin/kits/${priv.id}/official`, { official: true }, bearer(admin))).status).toBe(422);
    const pub = await importKit(app, user, sharedKitFiles(), { visibility: "everyone" });
    const r = await app.client.put(`/api/admin/kits/${pub.id}/official`, { official: true }, bearer(admin));
    expect(r.status).toBe(200);
    expect((await r.json()).is_official).toBe(true);
    expect((await app.client.put(`/api/admin/kits/${pub.id}/official`, { official: true }, bearer(user))).status).toBe(403);
    expect((await app.client.delete(`/api/kits/${pub.id}`, bearer(user))).status).toBe(204);
    const actions = (await app.ctx.db.select().from(auditLogs).where(eq(auditLogs.target_id, pub.id))).map((a) => a.action).sort();
    expect(actions).toEqual(["kit.delete", "kit.official", "kit.publish"]);
  });
});

describe("resolvedFor", () => {
  it("merges an app kit with the layers it builds on", async () => {
    const shared = await importKit(app, user);
    const appKit = await importKit(app, user, {
      "kit.json": JSON.stringify({ name: "Wealth app", layer: "app", app: "wealth", parents: ["NJ Core"] }),
      "tokens.json": JSON.stringify({ colors: [{ name: "primary", hex: "#123456", use: "" }] }),
    });
    expect(appKit.parent_ids).toEqual([shared.id]);
    const kit = await resolvedFor(app.ctx, appKit.id, 1);
    expect(kit.tokens.colors.find((c) => c.name === "primary")!.hex).toBe("#123456");
    expect(kit.tokens.colors.find((c) => c.name === "surface")!.from).toBe("shared");
    expect(kit.widgets.map((w) => w.name)).toEqual(["NjButton"]);
  });

  it("refuses a parent name it can't find", async () => {
    const r = await app.client.post(
      "/api/kits/import",
      { zip: await kitZip({ "kit.json": JSON.stringify({ name: "App", layer: "app", parents: ["Missing"] }), "tokens.json": "{}" }) },
      bearer(user),
    );
    expect(r.status).toBe(422);
    expect((await r.json()).detail).toContain("Missing");
  });
});

describe("zip limits (final review #6)", () => {
  it("refuses a zip whose files unpack past 50 MB, before unpacking them", async () => {
    const JSZip = (await import("jszip")).default;
    const zip = new JSZip();
    for (const [k, v] of Object.entries(sharedKitFiles())) zip.file(k, v);
    zip.file("screenshots/huge.png", Buffer.alloc(60 * 1024 * 1024));
    const b64 = (await zip.generateAsync({ type: "nodebuffer", compression: "DEFLATE" })).toString("base64");
    expect(b64.length).toBeLessThan(1024 * 1024);
    const r = await app.client.post("/api/kits/import", { zip: b64 }, bearer(user));
    expect(r.status).toBe(422);
    expect((await r.json()).detail).toContain("50 MB");
  });
});
