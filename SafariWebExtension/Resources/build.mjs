import { readFile, writeFile, mkdir } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";

const root = new URL(".", import.meta.url);
const output = new URL("Generated/background.js", root);
const result = await build({ entryPoints: [fileURLToPath(new URL("src/background.ts", root))], bundle: true, write: false,
  format: "iife", platform: "browser", target: "safari17", minify: true, charset: "ascii" });
const generated = result.outputFiles[0].text;
if (process.argv.includes("--check")) {
  const checkedIn = await readFile(output, "utf8");
  if (checkedIn !== generated) throw new Error("Generated Safari extension JavaScript is stale");
} else {
  await mkdir(new URL("Generated/", root), { recursive: true });
  await writeFile(output, generated);
}
