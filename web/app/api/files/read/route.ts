import { readDocument } from "@/server/documents";
import { HttpError } from "@/server/errors";
import { authenticate, json } from "@/server/http";
import { route } from "@/server/http/route";
import { maxUploadBytes } from "@/server/limits";

/**
 * POST multipart/form-data with one or more `file` fields: answers with the text read
 * from each (PDF, Word, Excel, PowerPoint, text). Nothing is stored; the client sends
 * the text with its request.
 */
export const POST = route(async (ctx, req) => {
  await authenticate(ctx, req);
  const max = await maxUploadBytes(ctx);
  let form: FormData;
  try {
    form = await req.formData();
  } catch {
    throw new HttpError(422, "Send the files as multipart/form-data in `file` fields.");
  }
  const files = form.getAll("file").filter((f): f is File => typeof f !== "string");
  if (!files.length) throw new HttpError(422, "No file was sent.");
  if (files.length > 10) throw new HttpError(422, "Send at most 10 files at once.");
  const out = [];
  for (const f of files) {
    if (f.size > max) throw new HttpError(422, `${f.name} is bigger than ${Math.floor(max / (1024 * 1024))} MB.`);
    out.push(await readDocument(f.name, Buffer.from(await f.arrayBuffer())));
  }
  return json({ files: out });
});
