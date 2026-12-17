/** The rule checker: anything outside the kit is reported, with where it is. */
import { describe, expect, it } from "vitest";
import { checkHtml, reportOk, type Report } from "@/server/kits/checker";
import { resolveKit } from "@/server/kits/resolve";
import { emptyTokens } from "@/server/kits/types";

const kit = resolveKit([
  {
    id: "k",
    name: "Kit",
    version: 1,
    layer: "shared",
    tokens: {
      ...emptyTokens(),
      colors: [
        { name: "primary", hex: "#0B4EA2", use: "" },
        { name: "white", hex: "#FFFFFF", use: "" },
      ],
      fonts: [{ family: "Inter", weights: [400, 600] }],
      type: [
        { name: "caption", size: 12, weight: 400, line_height: 16 },
        { name: "body", size: 14, weight: 400, line_height: 20 },
        { name: "title", size: 16, weight: 600, line_height: 22 },
      ],
      spacing: [4, 8, 16],
      radius: [8],
    },
    widgets: [{ name: "NjButton", kind: "Button", when_to_use: "", options: {}, required: [], layer: "shared", source: "" }],
    rules: [],
    patterns: [],
    fonts: [],
  },
]);

const page = (css: string, body = "") => `<!DOCTYPE html><html><head><style>${css}</style></head><body>${body}</body></html>`;
const status = (r: Report, check: string) => r.find((c) => c.check === check)?.status;
const fails = (r: Report, check: string) => r.filter((c) => c.check === check && c.status === "fail");

describe("checkHtml", () => {
  it("passes a page that uses only kit values", () => {
    const r = checkHtml(
      page(
        `body{font-family:Inter,sans-serif;color:#0B4EA2;background:#fff;font-size:14px;padding:16px}
         h1{font-size:16px;font-weight:600;border-radius:8px;margin:0 8px}`,
        `<button data-nj-widget="NjButton">Go</button>`,
      ),
      kit,
      [],
    );
    for (const c of r.filter((x) => x.check !== "rules")) expect(c.status, `${c.check}: ${c.detail}`).toBe("pass");
    expect(r.find((c) => c.check === "rules")!.detail).toMatch(/not machine-checked/);
    expect(reportOk(r)).toBe(true);
  });

  it("fails an off-kit colour and says where", () => {
    const r = checkHtml(page(".alert{color:#ff0000}"), kit, []);
    const f = fails(r, "colours");
    expect(f.length).toBe(1);
    expect(f[0].detail).toContain("#FF0000");
    expect(f[0].where).toContain(".alert");
  });

  it("accepts short hex and alpha variants of kit colours", () => {
    expect(status(checkHtml(page("p{color:#FFF;background:rgba(11,78,162,.5)}"), kit, []), "colours")).toBe("pass");
  });

  it("fails an off-kit colour inside a gradient", () => {
    const f = fails(checkHtml(page("p{background:linear-gradient(#0B4EA2, rgb(1,2,3))}"), kit, []), "colours");
    expect(f.map((x) => x.detail).join()).toContain("#010203");
  });

  it("checks SVG fill colours", () => {
    expect(status(checkHtml(page("", `<svg><path fill="#00ff00"/></svg>`), kit, []), "colours")).toBe("fail");
  });

  it("resolves CSS variables before checking", () => {
    expect(status(checkHtml(page(":root{--x:#00ff00} p{color:var(--x)}"), kit, []), "colours")).toBe("fail");
  });

  it("allows transparent, inherit and currentColor but not named colours", () => {
    expect(status(checkHtml(page("p{color:inherit;background:transparent;border-color:currentColor}"), kit, []), "colours")).toBe("pass");
    expect(status(checkHtml(page("p{color:red}"), kit, []), "colours")).toBe("fail");
  });

  it("checks font family, size and weight", () => {
    expect(status(checkHtml(page("p{font-family:Roboto,sans-serif}"), kit, []), "font-family")).toBe("fail");
    expect(status(checkHtml(page("p{font-size:15px}"), kit, []), "font-size")).toBe("fail");
    expect(status(checkHtml(page("p{font-weight:700}"), kit, []), "font-weight")).toBe("fail");
    expect(status(checkHtml(page("p{font-weight:bold}"), kit, []), "font-weight")).toBe("fail");
  });

  it("warns, not fails, on spacing and radius", () => {
    const r = checkHtml(page("p{padding:10px;border-radius:12px}"), kit, []);
    expect(status(r, "spacing")).toBe("warn");
    expect(status(r, "radius")).toBe("warn");
    expect(reportOk(r)).toBe(true);
  });

  it("checks widget names and approved new widgets", () => {
    expect(status(checkHtml(page("", `<div data-nj-widget="NjUnknown"></div>`), kit, []), "widgets")).toBe("fail");
    expect(status(checkHtml(page("", `<div data-nj-new="DateRange"></div>`), kit, []), "widgets")).toBe("fail");
    expect(status(checkHtml(page("", `<div data-nj-new="DateRange"></div>`), kit, ["DateRange"]), "widgets")).toBe("pass");
  });

  it("fails outside files", () => {
    expect(status(checkHtml(page("", `<img src="https://x.com/a.png">`), kit, []), "external")).toBe("fail");
    expect(status(checkHtml(page("@import url(http://cdn.x/f.css);"), kit, []), "external")).toBe("fail");
  });

  it("fails scripts that write styles, not class toggles", () => {
    expect(status(checkHtml(page("", `<script>el.style.background='#000'</script>`), kit, []), "scripts")).toBe("fail");
    expect(status(checkHtml(page("", `<script>el.classList.toggle('open')</script>`), kit, []), "scripts")).toBe("pass");
  });
});

describe("reportOk", () => {
  it("is false when anything fails", () => {
    expect(reportOk([{ check: "colours", status: "fail", detail: "", where: "" }])).toBe(false);
    expect(reportOk([{ check: "spacing", status: "warn", detail: "", where: "" }])).toBe(true);
  });
});

describe("checkHtml: values the first version missed (final review #7)", () => {
  it("fails a colour set on a custom property in any scope", () => {
    const r = checkHtml(page(".a{--x:#ff0000} :root{--x:#0B4EA2} p{color:var(--x)}"), kit, []);
    expect(fails(r, "colours").map((f) => f.detail).join()).toContain("#FF0000");
  });

  it("fails colour functions it can't read as kit colours", () => {
    for (const fn of ["oklch(60% 0.2 30)", "hwb(0 0% 0%)", "lab(50% 40 59)", "lch(50% 80 30)", "color(srgb 1 0 0)"]) {
      expect(fails(checkHtml(page(`p{color:${fn}}`), kit, []), "colours").length, fn).toBeGreaterThan(0);
    }
  });

  it("reads unquoted style and SVG attributes", () => {
    expect(fails(checkHtml(page("", `<p style=color:#ff0000>x</p>`), kit, []), "colours").length).toBe(1);
    expect(fails(checkHtml(page("", `<svg><rect fill=#ff0000 /></svg>`), kit, []), "colours").length).toBe(1);
  });

  it("fails scripts that style through other doors or call the network", () => {
    for (const js of ["Object.assign(el.style,{color:'red'})", "el.innerHTML='<b style=\"color:#f00\">x</b>'", "el.setAttribute('fill','#f00')", "fetch('https://example.com/x')", "new XMLHttpRequest()"]) {
      const r = checkHtml(`<!DOCTYPE html><html><body><script>${js}</script></body></html>`, kit, []);
      expect(reportOk(r), js).toBe(false);
    }
    expect(reportOk(checkHtml(`<!DOCTYPE html><html><body><button onclick='this.style.color="red"'>x</button></body></html>`, kit, []))).toBe(false);
  });

  it("does not read a url(#id) reference as a colour", () => {
    expect(fails(checkHtml(page("", `<svg><rect fill="url(#bad)" /></svg>`), kit, []), "colours")).toEqual([]);
  });
});
