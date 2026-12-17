/**
 * Quick checks on a generated page, against the rules the prompt gives the model. A page
 * that fails is sent back once for repair; it is kept even if the repair fails too.
 */

/** Tags that load something when the page opens (links people click don't count). */
const LOADS = /<(script|link|img|iframe|source|video|audio|embed|object)\b[^>]*?\s(?:src|href|data|srcset)\s*=\s*["']?\s*((?:https?:)?\/\/[^\s"'>]+)/gi;
const CSS_URL = /(?:@import\s+(?:url\()?|url\()\s*["']?\s*((?:https?:)?\/\/[^\s"')]+)/gi;

export function checkHtml(html: string): string[] {
  const problems: string[] = [];
  const lower = html.toLowerCase();
  if (!lower.includes("<html")) problems.push("There is no <html> element.");
  if (!lower.includes("</html>")) problems.push("The document ends before </html>: it is cut off.");
  if (lower.includes("<body") && !lower.includes("</body>")) problems.push("The <body> is never closed.");
  const outside = new Set<string>();
  for (const m of html.matchAll(LOADS)) outside.add(m[2]);
  for (const m of html.matchAll(CSS_URL)) outside.add(m[1]);
  if (outside.size) {
    const list = [...outside].slice(0, 5).join(", ");
    problems.push(`It loads files from outside the page (${list}). Inline everything: the network is on-premises, so these won't load.`);
  }
  return problems;
}
