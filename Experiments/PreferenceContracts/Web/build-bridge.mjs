import { copyFile, mkdir } from "node:fs/promises";
import { build } from "esbuild";

const destination = new URL("dist/bridge/", import.meta.url);
await mkdir(destination, { recursive: true });
for (const file of ["manifest.json", "popup.html"]) {
    await copyFile(new URL(`Bridge/${file}`, import.meta.url), new URL(file, destination));
}
await build({
    entryPoints: ["Bridge/background.ts", "Bridge/popup.ts"],
    outdir: "dist/bridge",
    bundle: true,
    platform: "browser",
    format: "iife",
    target: "es2022",
});
