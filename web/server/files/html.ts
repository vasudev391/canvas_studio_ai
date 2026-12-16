/**
 * Generated screens live as .html files under STORAGE_DIR, one per revision:
 * <STORAGE_DIR>/html/<chat owner id>/<chat id>/<revision id>.html. Nothing under
 * STORAGE_DIR is served as public static files: every read goes through a handler
 * that checks who is asking (see ./access.ts).
 */
import { createHash, randomUUID } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import path from "node:path";
import type { Settings } from "../config";
import type { Chat, Revision } from "../db/schema";

export interface StoredFile {
  id: string;
  file_path: string;
  sha256: string;
  size_bytes: number;
  html: string;
}

/** Writes [html] for a new revision of [chat], atomically, and says where it went. */
export function save(settings: Settings, chat: Pick<Chat, "id" | "user_id">, html: string, id: string = randomUUID()): StoredFile {
  const folder = path.join(settings.STORAGE_DIR, "html", chat.user_id, chat.id);
  mkdirSync(folder, { recursive: true });
  const data = Buffer.from(html, "utf8");
  const file = path.join(folder, `${id}.html`);
  const tmp = `${file}.tmp`;
  writeFileSync(tmp, data);
  renameSync(tmp, file);
  return { id, file_path: file, sha256: createHash("sha256").update(data).digest("hex"), size_bytes: data.length, html: "" };
}

/** The file on disk, or null for an imported row that keeps its HTML in the database (or a file that has gone). */
export const pathFor = (rev: Pick<Revision, "file_path">): string | null =>
  rev.file_path && existsSync(rev.file_path) ? rev.file_path : null;

/** The revision's HTML: from its file, or from the html column for imported rows. */
export function read(rev: Pick<Revision, "file_path" | "html">): string {
  if (rev.file_path) {
    const p = pathFor(rev);
    return p ? readFileSync(p, "utf8") : "";
  }
  return rev.html ?? "";
}

export function bytes(rev: Pick<Revision, "file_path" | "html">): Buffer | null {
  const p = pathFor(rev);
  if (p) return readFileSync(p);
  return rev.html ? Buffer.from(rev.html, "utf8") : null;
}
