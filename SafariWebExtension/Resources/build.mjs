import {readFile, writeFile, mkdir, readdir} from "node:fs/promises";
import {fileURLToPath} from "node:url";
import {createHash} from "node:crypto";
import {build} from "esbuild";

const root = new URL(".", import.meta.url);
const generated = new URL("Generated/", root);
const renderer = new URL("../../WebsiteRenderer/.build/", root);
const {outputs} = JSON.parse(await readFile(new URL("artifact-digests.json", renderer), "utf8"));
const files = new Map();
const read = path => readFile(new URL(path, root));
files.set("resolver.js", await read("../../Experiments/PreferenceContracts/Web/dist/resolver.js"));
files.set("vendor/PREACT_LICENSE.txt", await read("node_modules/preact/LICENSE"));
for (const name of [
    "vendor/darkreader.js", "vendor/DARK_READER_LICENSE.txt", "main-world/inline-style-bridge.js",
    "isolated/inline-style-lease.mjs", "isolated/applied-effect.mjs", "isolated/appearance-renderer.mjs",
]) {
    const bytes = await readFile(new URL(name,renderer));
    if (createHash("sha256").update(bytes).digest("hex") !== outputs[name]) throw new Error("Invalid renderer input " + name);
    files.set(name,bytes);
}
for (const entry of ["background","content"]) {
    const result = await build({
        entryPoints:[fileURLToPath(new URL("src/" + entry + ".ts", root))],
        bundle:true, write:false, format:"iife", platform:"browser", target:"safari17", minify:true, charset:"ascii",
        banner:entry === "background" ? {js:'import "./resolver.js";'} : undefined,
    });
    files.set(entry + ".js", result.outputFiles[0].contents);
}
const popup = await build({
    entryPoints:[fileURLToPath(new URL("src/popup.tsx", root))],
    bundle:true, write:false, format:"iife", platform:"browser", target:"safari17", minify:true, charset:"ascii",
    jsx:"automatic", jsxImportSource:"preact",
});
files.set("popup.js", popup.outputFiles[0].contents);
files.set("popup.css", await read("src/popup.css"));
files.set("popup.html", Buffer.from(`<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>Dark Mode for Safari</title>
  <link rel="stylesheet" href="popup.css">
  <script src="popup.js" defer></script>
</head>
<body>
  <main id="popup"></main>
</body>
</html>
`, "utf8"));

// A comparison never updates production resources, even after a failed build.
if (process.argv.includes("--check")) {
    const entries = await readdir(generated,{recursive:true,withFileTypes:true});
    for (const entry of entries) {
        const name = entry.parentPath.slice(fileURLToPath(generated).length) + "/" + entry.name;
        if (entry.isSymbolicLink() || (!entry.isDirectory() && !files.has(name.replace(/^\//,"")))) {
            throw new Error("Unexpected generated resource " + name);
        }
    }
    for (const [name,bytes] of files) {
        if (!(await readFile(new URL(name,generated))).equals(bytes)) throw new Error("Stale generated resource " + name);
    }
} else {
    for (const [name,bytes] of files) {
        const path = new URL(name,generated);
        await mkdir(new URL(".",path), {recursive:true});
        await writeFile(path,bytes);
    }
}
