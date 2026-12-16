/**
 * Reads the text out of an uploaded document so the model can use it (ported from the
 * Flutter app's DocumentReader). Text and code files, Word, Excel, PowerPoint,
 * OpenDocument and text-based PDFs. Images are not read here: they go to the model as pictures.
 */
import JSZip from "jszip";
import { inflateSync } from "node:zlib";

/** Most text one file may add to a request (about 15k tokens). */
export const MAX_CHARS = 60000;

const TEXT_EXT = new Set(
  "txt md markdown csv tsv json xml html htm yaml yml log ini toml sql dart js ts jsx tsx py java kt swift css scss sh rtf".split(" "),
);

const MIME: Record<string, string> = {
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  gif: "image/gif",
  webp: "image/webp",
  pdf: "application/pdf",
  docx: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  xlsx: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  pptx: "application/vnd.openxmlformats-officedocument.presentationml.presentation",
  html: "text/html",
  htm: "text/html",
  json: "application/json",
  csv: "text/csv",
  md: "text/markdown",
};

export const extOf = (name: string) => (name.includes(".") ? name.split(".").pop()!.toLowerCase() : "");
export const mimeFor = (name: string) => MIME[extOf(name)] ?? (TEXT_EXT.has(extOf(name)) ? "text/plain" : "application/octet-stream");

export interface ReadDocument {
  name: string;
  mime: string;
  size: number;
  text: string | null;
  /** Said to the user when the text couldn't be read in full. */
  note: string;
}

export async function readDocument(name: string, bytes: Buffer): Promise<ReadDocument> {
  const ext = extOf(name);
  const mime = mimeFor(name);
  let text: string | null = null;
  let note = "";
  try {
    if (mime.startsWith("image/")) {
      note = "Images are sent to the model as pictures.";
    } else if (TEXT_EXT.has(ext)) {
      text = bytes.toString("utf8");
    } else if (ext === "docx") {
      text = await zipXml(bytes, (n) => n === "word/document.xml", "w:p");
    } else if (ext === "pptx") {
      text = await zipXml(bytes, (n) => n.startsWith("ppt/slides/slide") && n.endsWith(".xml"), "a:p");
    } else if (ext === "xlsx") {
      text = await zipXml(bytes, (n) => n === "xl/sharedStrings.xml" || n.startsWith("xl/worksheets/sheet"), "row");
    } else if (ext === "odt" || ext === "ods" || ext === "odp") {
      text = await zipXml(bytes, (n) => n === "content.xml", "text:p");
    } else if (ext === "pdf") {
      text = pdfText(bytes);
      if (text.trim().length < 20) note = "Little or no text could be read from this PDF (it may be scanned). Paste the text or upload the Word file.";
    } else {
      note = "This file type isn't read. Supported: images, PDF, Word, Excel, PowerPoint, text and code files.";
    }
  } catch {
    text = null;
    note = "Couldn't read text from this file.";
  }
  if (text !== null) {
    text = text.replace(/[ \t]+/g, " ").replace(/\n{3,}/g, "\n\n").trim();
    if (text.length > MAX_CHARS) {
      text = `${text.slice(0, MAX_CHARS)}\n…[cut: the file is longer than the model can take at once]`;
      note ||= "Only the first part of this file is sent to the model.";
    }
    if (!text) text = null;
  }
  return { name, mime, size: bytes.length, text, note };
}

/** Sorts slide2.xml before slide10.xml. */
function natural(a: string, b: string): number {
  const n = (s: string) => Number(/(\d+)\.xml$/.exec(s)?.[1] ?? 0);
  const stem = (s: string) => s.replace(/\d+\.xml$/, "");
  return stem(a).localeCompare(stem(b)) || n(a) - n(b);
}

async function zipXml(bytes: Buffer, want: (name: string) => boolean, paragraphTag: string): Promise<string> {
  const zip = await JSZip.loadAsync(bytes);
  const names = Object.keys(zip.files)
    .filter((n) => !zip.files[n]!.dir && want(n))
    .sort(natural);
  const parts = await Promise.all(names.map((n) => zip.files[n]!.async("string")));
  return parts.map((xml) => xmlToText(xml, paragraphTag)).join("\n");
}

export function xmlToText(xml: string, paragraphTag: string): string {
  return xml
    .replace(new RegExp(`</${paragraphTag}>`, "g"), "\n")
    .replace(/<(w:tab|w:br|a:br)[^>]*\/>/g, " ")
    .replace(/<\/(c|text:span)>/g, " ")
    .replace(/<[^>]+>/g, "")
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"')
    .replace(/&apos;/g, "'")
    .replace(/&amp;/g, "&");
}

/** Basic PDF text: inflates content streams and reads Tj / TJ strings. Good for exported PDFs, not scans. */
export function pdfText(bytes: Buffer): string {
  const raw = bytes.toString("latin1");
  const out: string[] = [];
  const streamRe = /stream\r?\n/g;
  let m: RegExpExecArray | null;
  while ((m = streamRe.exec(raw))) {
    const start = m.index + m[0].length;
    const end = raw.indexOf("endstream", start);
    if (end < 0) break;
    const dict = raw.slice(Math.max(0, m.index - 400), m.index);
    const chunk = bytes.subarray(start, end);
    let content = "";
    if (dict.includes("/FlateDecode")) {
      try {
        content = inflateSync(chunk).toString("latin1");
      } catch {
        content = "";
      }
    } else content = chunk.toString("latin1");
    if (content.includes("BT")) out.push(pdfOperators(content));
    streamRe.lastIndex = end + 9;
  }
  return out.join("");
}

function pdfOperators(s: string): string {
  let out = "";
  for (const [t] of s.matchAll(/\((?:\\.|[^\\)])*\)\s*Tj|\[(?:[^\]]*)\]\s*TJ|T\*|ET|Td|TD/g)) {
    if (t === "ET" || t === "T*") out += "\n";
    else if (t === "Td" || t === "TD") out += " ";
    else for (const [str] of t.matchAll(/\((?:\\.|[^\\)])*\)/g)) out += pdfString(str);
  }
  return out;
}

function pdfString(s: string): string {
  return s
    .slice(1, -1)
    .replace(/\\([nrtbf()\\])/g, (_, c: string) => (c === "n" ? "\n" : c === "r" ? "" : c === "t" ? " " : c))
    .replace(/\\([0-7]{1,3})/g, (_, o: string) => String.fromCharCode(parseInt(o, 8)));
}
