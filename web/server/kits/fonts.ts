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
