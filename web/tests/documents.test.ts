import JSZip from "jszip";
import { deflateSync } from "node:zlib";
import { afterEach, beforeEach, describe, expect, it } from "vitest";
import { readDocument } from "@/server/documents";
import { scanProject } from "@/server/projects/scan";
import { bearer, testApp, USER_EMAIL, USER_PW, type TestApp } from "./helpers";

async function docx(paragraphs: string[]) {
  const zip = new JSZip();
  const body = paragraphs.map((p) => `<w:p><w:r><w:t>${p.replace(/&/g, "&amp;")}</w:t></w:r></w:p>`).join("");
  zip.file("word/document.xml", `<w:document><w:body>${body}</w:body></w:document>`);
  return zip.generateAsync({ type: "nodebuffer" });
}

function pdf(lines: string[]) {
  const content = `BT /F1 12 Tf ${lines.map((l) => `(${l}) Tj T*`).join(" ")} ET`;
  const stream = deflateSync(Buffer.from(content, "latin1"));
  return Buffer.concat([
    Buffer.from(`%PDF-1.4\n4 0 obj << /Length ${stream.length} /Filter /FlateDecode >>\nstream\n`, "latin1"),
    stream,
    Buffer.from("\nendstream\nendobj\n%%EOF", "latin1"),
  ]);
}

describe("reading documents", () => {
  it("reads Word paragraphs as lines", async () => {
    const r = await readDocument("brief.docx", await docx(["Loan app", "Screens: Apply & Status"]));
    expect(r.text).toBe("Loan app\nScreens: Apply & Status");
    expect(r.note).toBe("");
  });

  it("reads text from a compressed PDF", async () => {
    const r = await readDocument("srs.pdf", pdf(["Login with OTP", "Resend after 30 seconds"]));
    expect(r.text).toContain("Login with OTP");
    expect(r.text).toContain("Resend after 30 seconds");
  });

  it("says so when a PDF has no text (a scan)", async () => {
    const r = await readDocument("scan.pdf", Buffer.from("%PDF-1.4\n%%EOF"));
    expect(r.text).toBeNull();
    expect(r.note).toMatch(/scanned/);
  });

  it("cuts very long text and says so", async () => {
    const r = await readDocument("big.txt", Buffer.from("x ".repeat(40000)));
    expect(r.text!.length).toBeLessThan(61000);
    expect(r.note).toMatch(/first part/);
  });

  it("doesn't read unknown types", async () => {
    const r = await readDocument("app.exe", Buffer.from([1, 2, 3]));
    expect(r.text).toBeNull();
    expect(r.note).toMatch(/isn't read/);
  });
});

describe("scanning a Flutter project", () => {
  it("finds colours, widgets, sizes and the state library", () => {
    const { profile, state_management } = scanProject([
      { name: "pubspec.yaml", text: "dependencies:\n  flutter_riverpod: ^2.0.0" },
      {
        name: "lib/theme.dart",
        text: "class AppColors { static const primary = Color(0xFF0B3D91); }\nText('a', style: TextStyle(fontSize: 24, fontFamily: 'Inter'))\nPadding(padding: EdgeInsets.all(16))",
      },
      { name: "lib/button.dart", text: "class NjButton extends StatelessWidget {}\nclass _Private extends StatelessWidget {}\nNjButton(); NjButton();" },
      { name: "README.md", text: "Color(0xFF000000)" },
    ]);
    expect(state_management).toBe("Riverpod");
    expect(profile.colors).toEqual([{ name: "primary", hex: "#0B3D91" }]);
    expect(profile.widgets).toEqual([{ name: "NjButton", kind: "Button", uses: 2, reuse: true }]);
    expect(profile.font_family).toBe("Inter");
    expect(profile.spacing).toEqual([16]);
    expect(profile.scanned_files).toBe(3);
  });
});

describe("the files and projects API", () => {
  let app: TestApp;
  let user: string;
  beforeEach(async () => {
    app = await testApp();
    user = await app.token(USER_EMAIL, USER_PW);
  });
  afterEach(() => app.close());

  it("reads uploaded files and stores nothing", async () => {
    const form = new FormData();
    form.append("file", new File([new Uint8Array(await docx(["Hello"]))], "a.docx"));
    form.append("file", new File(["plain"], "b.txt", { type: "text/plain" }));
    const r = await app.client.request("POST", "/api/files/read", { body: form, headers: bearer(user) });
    expect(r.status).toBe(200);
    expect((await r.json()).files.map((f: { name: string; text: string }) => [f.name, f.text])).toEqual([
      ["a.docx", "Hello"],
      ["b.txt", "plain"],
    ]);
  });

  it("needs a session to read files", async () => {
    const form = new FormData();
    form.append("file", new File(["x"], "b.txt"));
    expect((await app.client.request("POST", "/api/files/read", { body: form })).status).toBe(401);
  });

  it("builds a project's profile from its Dart files when none is sent", async () => {
    const files = [{ name: "lib/card.dart", mime: "text/plain", text: "class FundCard extends StatelessWidget {}\nFundCard()" }];
    const r = await app.client.post("/api/projects", { name: "Funds", files }, bearer(user));
    expect(r.status).toBe(200);
    const p = await r.json();
    expect(p.widget_count).toBe(1);
    const prof = await (await app.client.get(`/api/projects/${p.id}/profile`, bearer(user))).json();
    expect(prof.widgets[0].name).toBe("FundCard");
  });

  it("refuses a project with no Dart files", async () => {
    const r = await app.client.post("/api/projects", { name: "Empty", files: [{ name: "a.txt", text: "x" }] }, bearer(user));
    expect(r.status).toBe(422);
  });
});
