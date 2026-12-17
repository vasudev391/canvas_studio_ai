/**
 * Pulls CSS values out of a generated page: <style> rules, style="" attributes and SVG
 * colour attributes, with var(--x) resolved. Small and regex-based on purpose: it only
 * reads pages our own model wrote, and it needs no extra package.
 */

export interface Declaration {
  prop: string;
  value: string;
  where: string;
}

/** Character references in attribute values: &#35;f00 is #f00 to the browser. */
const decode = (v: string) =>
  v
    .replace(/&#(\d+);?/g, (_m, n: string) => String.fromCharCode(Number(n)))
    .replace(/&#x([0-9a-f]+);?/gi, (_m, n: string) => String.fromCharCode(parseInt(n, 16)))
    .replace(/&quot;/g, '"')
    .replace(/&amp;/g, "&");

const stripComments = (css: string) => css.replace(/\/\*[\s\S]*?\*\//g, "");

/** "a:b; c:d" → [[a,b],[c,d]] (keeps `;` inside url(...) and quotes intact enough for our use). */
function splitDecls(body: string): [string, string][] {
  const out: [string, string][] = [];
  for (const part of body.split(/;(?![^(]*\))/)) {
    const i = part.indexOf(":");
    if (i <= 0) continue;
    const prop = part.slice(0, i).trim().toLowerCase();
    const value = part.slice(i + 1).replace(/!important/i, "").trim();
    if (prop && value) out.push([prop, value]);
  }
  return out;
}

/** Every innermost `selector { body }` block; @media wrappers fall away naturally. */
function rules(css: string): { selector: string; body: string }[] {
  const out: { selector: string; body: string }[] = [];
  let text = stripComments(css);
  const re = /([^{}]*)\{([^{}]*)\}/g;
  // Peel innermost blocks until none are left (handles @media { a { } }).
  for (let guard = 0; guard < 5 && re.test(text); guard++) {
    re.lastIndex = 0;
    text = text.replace(re, (_m, sel: string, body: string) => {
      const selector = sel.trim();
      if (!selector.startsWith("@")) out.push({ selector, body });
      return "";
    });
  }
  return out;
}

/** A short label for an element: <div#id.class>. */
function tagLabel(tag: string): string {
  const name = /^<\s*([\w-]+)/.exec(tag)?.[1] ?? "element";
  const id = /\sid\s*=\s*["']([^"']+)/.exec(tag)?.[1];
  const cls = /\sclass\s*=\s*["']([^"']+)/.exec(tag)?.[1]?.trim().split(/\s+/)[0];
  return `<${name}${id ? `#${id}` : ""}${cls ? `.${cls}` : ""}>`;
}

export const styleBlocks = (html: string) => [...html.matchAll(/<style\b[^>]*>([\s\S]*?)<\/style>/gi)].map((m) => m[1]);
export const scriptBlocks = (html: string) => [...html.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/gi)].map((m) => m[1]);

/** All declarations on the page, custom properties resolved where they are used. */
export function declarations(html: string): Declaration[] {
  const raw: Declaration[] = [];
  for (const css of styleBlocks(html)) {
    for (const r of rules(css)) for (const [prop, value] of splitDecls(r.body)) raw.push({ prop, value, where: r.selector });
  }
  const noScripts = html.replace(/<script\b[\s\S]*?<\/script>/gi, "").replace(/<style\b[\s\S]*?<\/style>/gi, "");
  for (const m of noScripts.matchAll(/<[a-zA-Z][^>]*>/g)) {
    const tag = m[0];
    // Quoted or not: style="a:b", style='a:b' and style=a:b all style the element.
    const style = /\sstyle\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/i.exec(tag);
    if (style) for (const [prop, value] of splitDecls(decode(style[1] ?? style[2] ?? style[3] ?? ""))) raw.push({ prop, value, where: `${tagLabel(tag)} style` });
    for (const a of tag.matchAll(/\s(fill|stroke|stop-color|flood-color|lighting-color|color|bgcolor|to|from|values)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))/gi)) {
      const prop = a[1].toLowerCase();
      raw.push({ prop: prop === "bgcolor" ? "background-color" : ["to", "from", "values"].includes(prop) ? "fill" : prop, value: decode(a[2] ?? a[3] ?? a[4] ?? "").trim(), where: `${tagLabel(tag)} ${prop}` });
    }
  }
  const vars = new Map<string, string>();
  for (const d of raw) if (d.prop.startsWith("--")) vars.set(d.prop, d.value);
  const resolve = (value: string, depth = 0): string =>
    depth > 5
      ? value
      : value.replace(/var\(\s*(--[\w-]+)\s*(?:,\s*([^)]*))?\)/g, (_m, name: string, fallback?: string) =>
          resolve(vars.get(name) ?? fallback ?? "", depth + 1),
        );
  // Custom properties are kept too: a colour set on one in any scope is on the page somewhere.
  return raw.map((d) => (d.prop.startsWith("--") ? d : { ...d, value: resolve(d.value) }));
}
