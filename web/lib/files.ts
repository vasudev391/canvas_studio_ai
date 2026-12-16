import { api, errorMessage } from "./api/client";
import type { FileIn } from "./api/types";

/** Text-like files are read as text; images as data URLs. */
const TEXT = /\.(txt|md|csv|json|html?|xml|ya?ml|dart|js|ts|tsx|css)$/i;
export const IMAGE_TYPES = "image/png,image/jpeg,image/webp,image/gif";
const DOCS = /\.(pdf|docx|xlsx|pptx|odt|ods|odp)$/i;
export const DOC_TYPES = ".pdf,.docx,.xlsx,.pptx,.odt,.ods,.odp,.txt,.md,.csv,.json,.html,.xml,.yaml,.yml,.rtf";
export const ACCEPT = `${IMAGE_TYPES},${DOC_TYPES}`;
const MAX_BYTES = 8 * 1024 * 1024;

export type Picked = FileIn & { id: string; size: number; kind: "image" | "text" };

let n = 0;

/** Reads a picked file for a request, or explains why it can't be sent. */
export async function readFile(file: File): Promise<Picked | { error: string }> {
  if (file.size > MAX_BYTES) return { error: `${file.name} is larger than 8 MB.` };
  const base = { id: `f${++n}`, name: file.name, mime: file.type || "application/octet-stream", size: file.size };
  if (file.type.startsWith("image/")) {
    const data_url = await new Promise<string>((resolve, reject) => {
      const r = new FileReader();
      r.onload = () => resolve(String(r.result));
      r.onerror = () => reject(r.error);
      r.readAsDataURL(file);
    });
    return { ...base, kind: "image", data_url };
  }
  if (file.type.startsWith("text/") || TEXT.test(file.name)) return { ...base, kind: "text", text: await file.text() };
  if (DOCS.test(file.name)) {
    // The server reads the text out of documents; nothing is stored until the request is sent.
    try {
      const form = new FormData();
      form.append("file", file);
      const { files } = await api<{ files: { text: string | null; note: string; mime: string }[] }>("/files/read", { method: "POST", body: form });
      const read = files[0]!;
      if (!read.text) return { error: `${file.name}: ${read.note || "No text could be read."}` };
      return { ...base, mime: read.mime, kind: "text", text: read.text };
    } catch (e) {
      return { error: `${file.name}: ${errorMessage(e)}` };
    }
  }
  return { error: `${file.name} isn't a file the model can read. Use images, PDF, Word, Excel, PowerPoint or text files.` };
}

/** The request body form of picked files. */
export const toFileIn = (files: Picked[]): FileIn[] => files.map(({ name, mime, text, data_url }) => ({ name, mime, text, data_url }));

export const sizeLabel = (bytes: number) => (bytes < 1024 * 1024 ? `${Math.max(1, Math.round(bytes / 1024))} KB` : `${(bytes / 1024 / 1024).toFixed(1)} MB`);
