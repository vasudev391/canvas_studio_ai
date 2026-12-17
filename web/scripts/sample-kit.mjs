// Zips each layer of samples/kits/nj-demo into samples/kits/nj-demo-<layer>.zip for import.
import { readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import path from "node:path";
import JSZip from "jszip";

const root = path.join(import.meta.dirname, "..", "samples", "kits", "nj-demo");

const walk = (dir) => readdirSync(dir).flatMap((n) => (statSync(path.join(dir, n)).isDirectory() ? walk(path.join(dir, n)) : [path.join(dir, n)]));

for (const layer of ["core", "eva"]) {
  const zip = new JSZip();
  for (const f of walk(path.join(root, layer))) zip.file(path.relative(path.join(root, layer), f).split(path.sep).join("/"), readFileSync(f));
  const out = path.join(root, "..", `nj-demo-${layer}.zip`);
  writeFileSync(out, await zip.generateAsync({ type: "nodebuffer", compression: "DEFLATE" }));
  console.log(`Wrote ${path.relative(process.cwd(), out)}`);
}
