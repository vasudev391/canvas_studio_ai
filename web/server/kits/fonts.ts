/** Adds the kit's own font files to a finished screen as inline @font-face rules, so the preview shows the real font offline. */
import type { ResolvedKit } from "./types";

const MIME: Record<string, string> = { woff2: "font/woff2", woff: "font/woff", ttf: "font/ttf", otf: "font/otf" };

export function inlineFonts(html: string, kit: Pick<ResolvedKit, "fonts">, readFont: (rel: string) => Buffer | null): string {
  const lower = html.toLowerCase();
  const rules: string[] = [];
  for (const f of kit.fonts) {
    if (!lower.includes(f.family.toLowerCase())) continue;
    const data = readFont(f.file);
    if (!data) continue;
    const ext = f.file.split(".").pop()!.toLowerCase();
    rules.push(`@font-face{font-family:"${f.family}";font-weight:${f.weight};font-display:swap;src:url(data:${MIME[ext] ?? "font/woff2"};base64,${data.toString("base64")}) format("${ext === "ttf" ? "truetype" : ext === "otf" ? "opentype" : ext}")}`);
  }
  if (!rules.length) return html;
  const style = `<style data-nj-fonts>${rules.join("\n")}</style>`;
  return /<\/head>/i.test(html) ? html.replace(/<\/head>/i, `${style}</head>`) : style + html;
}

/** What this module adds to a saved screen; taken off again before the page goes back to the model or the checker. */
export const stripAdded = (html: string) => html.replace(/<style data-nj-(?:fonts|reset)>[\s\S]*?<\/style>/g, "");

/**
 * Turns off browser defaults that would put off-kit values on screen without being written
 * in the page: bold 32px headings, link blue, Times. The page's own rules come after and win.
 */
export function addReset(html: string, kit: Pick<ResolvedKit, "tokens">): string {
  const family = kit.tokens.fonts[0]?.family;
  const body = kit.tokens.type.find((t) => t.name.toLowerCase() === "body") ?? kit.tokens.type[0];
  const base = [family ? `font-family:"${family}",sans-serif` : "", body ? `font-size:${body.size}px;font-weight:${body.weight}` : ""].filter(Boolean).join(";");
  const css = `h1,h2,h3,h4,h5,h6,b,strong,th,small,big{font:inherit}a{color:inherit}button,input,select,textarea{font:inherit;color:inherit}${base ? `body{${base}}` : ""}`;
  const style = `<style data-nj-reset>${css}</style>`;
  return /<head[^>]*>/i.test(html) ? html.replace(/<head[^>]*>/i, (m) => m + style) : style + html;
}
