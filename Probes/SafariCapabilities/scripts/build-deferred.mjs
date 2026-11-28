import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { build, version } from "esbuild";
import { auditedFiles, verifyCandidate } from "./build.mjs";

const root = fileURLToPath(new URL("../", import.meta.url));
const umd = "node_modules/darkreader/darkreader.js";
const adapter = "extension/deferred-loader.ts";
const sha256 = bytes => createHash("sha256").update(bytes).digest("hex");

export async function buildDeferred() {
    const dist = await verifyCandidate();
    const source = await readFile(join(root, umd));
    assert.equal(sha256(source), auditedFiles["darkreader.js"]);
    const {outputFiles, metafile} = await build({
        absWorkingDir: root, entryPoints: ["extension/content.ts"], bundle: true, write: false,
        format: "iife", target: "es2020", charset: "utf8", metafile: true,
        plugins: [{
            name: "offline-deferred",
            setup(builder) {
                builder.onResolve({filter: /^\.\/candidate-loader\.ts$/}, ({importer}) => {
                    if (importer === join(root, "extension/content.ts")) return {path: join(root, adapter)};
                });
                // The package declares type=module. A .cjs name selects the UMD CommonJS arm.
                // esbuild receives the same buffer whose digest we checked.
                builder.onResolve({filter: /^darkreader\/darkreader\.js$/}, () =>
                    ({path: "darkreader.cjs", namespace: "audited"}));
                builder.onLoad({filter: /^darkreader\.cjs$/, namespace: "audited"}, () => ({contents: source, loader: "js"}));
            },
        }],
    });
    assert.equal(outputFiles.length, 1);
    const output = Object.values(metafile.outputs)[0];
    assert.deepEqual(output.imports, []);
    assert.deepEqual(metafile.inputs[adapter].imports.filter(edge => edge.path === "audited:darkreader.cjs")
        .map(edge => edge.kind), ["require-call"]);
    assert.equal(metafile.inputs["audited:darkreader.cjs"].bytes, source.length);
    const script = outputFiles[0].text;
    // Check the emitted call site as well as the observed runtime effects. The pinned UMD
    // uses Function.prototype as a default callback and never calls the constructor.
    assert.equal(script.match(/\brequire_darkreader\b/g)?.length, 2);
    assert.match(script, /var require_darkreader = __commonJS\(/);
    assert.match(script, /if \(!isCurrent\(\)\) return false;\s*candidate = require_darkreader\(\);/);
    assert.doesNotMatch(script, /\bimport\s*\(|\beval\b|\bFunction\b(?!\.prototype\b)/);
    return {script, provenance: {
        package: "darkreader", version: dist.version, lockIntegrity: dist.integrity,
        compilerInput: umd, inputBytes: source.length, inputSHA256: sha256(source),
        license: "MIT", licenseFile: "node_modules/darkreader/LICENSE", licenseSHA256: auditedFiles.LICENSE,
        esbuild: version, bundleSHA256: sha256(outputFiles[0].contents), bundleBytes: outputFiles[0].contents.length,
        dynamicImportCalls: 0, evalReferences: 0, functionConstructorCalls: 0,
        dependencyKind: "require-call", emittedImports: output.imports, guardedFactoryCallSites: 1,
    }};
}
