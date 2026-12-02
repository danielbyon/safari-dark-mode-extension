import {copyFile, mkdir, mkdtemp, readFile, rm, writeFile} from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import {fileURLToPath} from "node:url";
import {readAdaptedRenderer} from "./adapted-renderer.mjs";

const packageRoot = fileURLToPath(new URL("../", import.meta.url));
const proxyRestoration = process.argv.includes("--proxy-restoration");
const outputRoot = proxyRestoration
    ? path.join(await mkdtemp(path.join(os.tmpdir(), "restoration-renderer-comparison-")), "dist")
    : path.join(packageRoot, "dist");
const files = [
    "manifest.json",
    "popup/popup.html",
    "popup/popup.css",
    "scripts/cssom-notifier.js",
    "scripts/message-bridge.js",
    "scripts/popup.js",
    "scripts/preview-eligibility-fixture.js",
    "vendor/DARK_READER_LICENSE.txt",
];

const renderer = await readAdaptedRenderer({proxyRestoration});

await rm(outputRoot, {recursive: true, force: true});
for (const relativePath of files) {
    const source = path.join(packageRoot, relativePath);
    const destination = path.join(outputRoot, relativePath);
    await mkdir(path.dirname(destination), {recursive: true});
    await copyFile(source, destination);
}

await writeFile(path.join(outputRoot, "vendor/darkreader.js"), renderer);
if (proxyRestoration) {
    const manifestPath = path.join(outputRoot, "manifest.json");
    const manifest = JSON.parse(await readFile(manifestPath, "utf8"));
    manifest.name = "Website Renderer Restoration Comparison";
    manifest.version = "0.2.0";
    manifest.action.default_title = manifest.name;
    await writeFile(manifestPath, JSON.stringify(manifest, null, 4) + "\n");
}

console.log("Built temporary extension files at " + outputRoot);
