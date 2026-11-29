import assert from "node:assert/strict";
import { copyFile, mkdir, readFile, readdir, rm, writeFile } from "node:fs/promises";
import { basename, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { build } from "esbuild";
import { fixtureOrigins } from "../extension/marker-lab.ts";
import { parseOrigins } from "../fixtures/origins.mjs";
import { resourceReceipt } from "./build.mjs";

const root = fileURLToPath(new URL("../", import.meta.url));
const variant = "mv3-marker-only";
const files = ["background.js", "manifest.json", "marker-only.js", "marker-popup.js", "popup.html"];
const hosts = ["http://127.0.0.1/*", "http://localhost/*"];
const manifest = {
    manifest_version: 3, name: "Safari Capabilities MV3 Marker Only", version: "0.1.0",
    permissions: ["storage", "tabs", "webNavigation", "alarms"], host_permissions: hosts,
    background: {service_worker: "background.js"},
    content_scripts: [{matches: hosts, all_frames: true, run_at: "document_start", js: ["marker-only.js"]}],
    action: {default_title: "Marker measurement", default_popup: "popup.html"},
};

// Both entry points use the fixed lab origins. The background retains grant calibration
// and receives a reader that refuses every request.
const markerLab = {
    name: "marker-lab",
    setup(builder) {
        const lab = join(root, "extension/marker-lab.ts");
        builder.onResolve({filter: /^\.\/fixture-config\.ts$/}, () => ({path: lab}));
        builder.onResolve({filter: /^\.\/(candidate-loader|resource-loader)\.ts$/}, args => {
            if (args.importer === join(root, "extension/background.ts")) {
                return {path: lab};
            }
        });
    },
};

export async function stageMarkerPackage(outputRoot = join(root, ".build"), overrides = process.env.SAFARI_PROBE_ORIGINS) {
    if (overrides !== undefined) assert.deepEqual(parseOrigins(overrides), fixtureOrigins, "Expected the exact marker lab origins");
    const staged = join(outputRoot, variant);
    const extension = join(staged, "extension");
    const bundle = await build({
        absWorkingDir: root, entryPoints: ["extension/marker-only.ts", "extension/marker-popup.ts", "extension/background.ts"],
        bundle: true, outdir: extension, write: false, metafile: true, format: "iife", target: "es2020", charset: "utf8",
        plugins: [markerLab],
    });
    const allowedInputs = new Set([
        "extension/marker-only.ts", "extension/marker-popup.ts", "extension/marker-lab.ts",
        "extension/background.ts", "extension/eligibility.ts", "extension/lifecycle.ts", "extension/schedule.ts",
        "extension/resource-loader.ts", "extension/native-dark.ts", "extension/receiver-binding.ts",
    ]);
    for (const input of Object.keys(bundle.metafile.inputs)) {
        assert.ok(allowedInputs.has(input), `Unexpected marker package input: ${input}`);
    }
    for (const output of Object.values(bundle.metafile.outputs)) assert.deepEqual(output.imports, []);
    await rm(extension, {recursive: true, force: true});
    await mkdir(extension, {recursive: true});
    for (const file of bundle.outputFiles) await writeFile(join(extension, basename(file.path)), file.contents);
    await copyFile(join(root, "extension/marker-popup.html"), join(extension, "popup.html"));
    await writeFile(join(extension, "manifest.json"), `${JSON.stringify(manifest, null, 2)}\n`);
    const receipt = {variant, mode: "marker-only", ...await resourceReceipt(extension)};
    await writeFile(join(staged, "resources.sha256.json"), `${JSON.stringify(receipt, null, 2)}\n`);
    await verifyMarkerPackage(staged, extension);
}

export async function verifyMarkerPackage(staged, packaged) {
    const entries = await readdir(packaged, {withFileTypes: true});
    assert.deepEqual(entries.map(file => file.name).sort(), files, "Unexpected marker package files");
    assert.ok(entries.every(file => file.isFile()), "Expected only regular marker package files");
    assert.deepEqual(JSON.parse(await readFile(join(packaged, "manifest.json"), "utf8")), manifest);
    for (const name of ["popup.html", "marker-popup.js", "marker-only.js"]) {
        assert.doesNotMatch(await readFile(join(packaged, name), "utf8"), /candidate|darkreader|packaged-control/i);
    }
    for (const name of files.filter(file => file.endsWith(".js"))) {
        const script = await readFile(join(packaged, name), "utf8");
        assert.doesNotMatch(script, /DarkReader|packaged-control\.mjs|createCandidateLoader|privileged-get-dispatched|setFetchMethod|\bimport\s*\(/i);
    }
    const receipt = JSON.parse(await readFile(join(staged, "resources.sha256.json"), "utf8"));
    const actual = await resourceReceipt(packaged);
    assert.deepEqual(receipt, {variant, mode: "marker-only", ...actual});
    console.log(`Verified ${variant} resources: ${actual.sha256}`);
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
    if (process.argv.length === 2) await stageMarkerPackage();
    else {
        assert.equal(process.argv[2], "verify");
        assert.equal(process.argv.length, 5);
        await verifyMarkerPackage(process.argv[3], process.argv[4]);
    }
}
