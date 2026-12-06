// Loads a QML `.pragma library` JS file into a fresh node:vm context so tests can call its top-level functions.
// QML-only lines (.pragma, .import) are dropped first; paths are relative to the repo root.
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";
import vm from "node:vm";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");

export function load(path) {
  const src = readFileSync(resolve(root, path), "utf8")
    .split("\n")
    .filter(l => !/^\s*\.(pragma|import)\b/.test(l))
    .join("\n");
  const ctx = vm.createContext({});
  vm.runInContext(src, ctx, { filename: path });
  return ctx;
}
