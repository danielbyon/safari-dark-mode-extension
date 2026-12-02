import {copyFile, mkdir, mkdtemp, readFile, writeFile} from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import {fileURLToPath, pathToFileURL} from "node:url";
import {readAdaptedRenderer} from "./adapted-renderer.mjs";

const root = new URL("../", import.meta.url);
const title = "Public Site Renderer Comparison";
const manifest = {
    manifest_version: 3,
    name: title,
    version: "0.1.0",
    description: "Disposable manual rendering comparison on three approved public pages.",
    host_permissions: ["https://en.wikipedia.org/*", "https://developer.mozilla.org/*", "https://www.openstreetmap.org/*"],
    action: {default_popup: "popup/popup.html", default_title: title},
    content_scripts: [{
        matches: ["https://en.wikipedia.org/w/index.php", "https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/input",
            "https://www.openstreetmap.org/"],
        js: ["scripts/comparison-content.js"],
        all_frames: false,
        run_at: "document_idle",
    }],
};

export async function buildPublicComparison({proxyRestoration = false} = {}) {
    const renderer = await readAdaptedRenderer({proxyRestoration});
    const comparisonTitle = proxyRestoration ? "Public Site Renderer Restoration Comparison" : title;
    const comparisonManifest = proxyRestoration ? {...manifest, name: comparisonTitle, version: "0.2.0",
        action: {...manifest.action, default_title: comparisonTitle}} : manifest;
    const adapter = await readFile(new URL("scripts/public-comparison.js", root), "utf8");
    const template = adapter.split("/* Insert frozen renderer here */");
    if (template.length !== 2) throw new Error("Expected one renderer insertion point.");
    const entry = Buffer.concat([Buffer.from(template[0] + "/* Frozen renderer begins */\n"), renderer,
        Buffer.from("\n/* Frozen renderer ends */" + template[1])]);
    const popup = await readFile(new URL("scripts/popup.js", root), "utf8");
    const popupHtml = await readFile(new URL("popup/popup.html", root), "utf8");
    const destination = await mkdtemp(path.join(os.tmpdir(), "public-renderer-comparison-"));
    const output = pathToFileURL(path.join(destination, "dist") + path.sep);
    await Promise.all(["popup/", "scripts/", "vendor/"].map((folder) => mkdir(new URL(folder, output), {recursive: true})));
    await Promise.all([
        writeFile(new URL("manifest.json", output), JSON.stringify(comparisonManifest, null, 4) + "\n"),
        writeFile(new URL("scripts/comparison-content.js", output), entry),
        writeFile(new URL("scripts/popup.js", output), popup.replace("Open the local fixture to use this probe.",
            "Open an approved comparison page with Safari access.")),
        writeFile(new URL("popup/popup.html", output), popupHtml.replace(/Website renderer(?: probe)?/g, comparisonTitle)),
        writeFile(new URL("vendor/darkreader.js", output), renderer),
        ...["popup/popup.css", "vendor/DARK_READER_LICENSE.txt"].map((file) => copyFile(new URL(file, root), new URL(file, output))),
    ]);
    return output;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
    process.stdout.write(fileURLToPath(await buildPublicComparison({proxyRestoration: process.argv.includes("--proxy-restoration")})) + "\n");
}
