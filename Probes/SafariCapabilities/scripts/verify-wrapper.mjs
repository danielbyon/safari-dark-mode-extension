import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFile, readdir } from "node:fs/promises";
import { join } from "node:path";
import { auditedFiles } from "./build.mjs";

const [variant, staged, packaged] = process.argv.slice(2);
const receipt = JSON.parse(await readFile(join(staged, "resources.sha256.json"), "utf8"));
assert.equal(receipt.variant, variant);
const manifest = JSON.parse(await readFile(join(packaged, "manifest.json"), "utf8"));
const umdAccess = variant === "mv3-umd-access";
const ordered = variant.endsWith("-ordered-preflight");
const mode = ordered ? "ordered-preflight" : "dynamic";
assert.equal(receipt.mode, mode);
if (variant === "mv3-control-access" || umdAccess) {
    const resources = umdAccess ? ["packaged-control.mjs", "darkreader.js"] : ["packaged-control.mjs"];
    assert.equal(manifest.manifest_version, 3);
    assert.deepEqual(manifest.web_accessible_resources, [
        {resources, matches: ["http://127.0.0.1/*"]},
    ]);
    for (const name of resources) assert.ok(Object.hasOwn(receipt.files, name), `Missing declared resource: ${name}`);
} else {
    assert.equal(variant, `mv${manifest.manifest_version}${ordered ? "-ordered-preflight" : ""}`);
    assert.equal(manifest.web_accessible_resources, undefined);
}
assert.deepEqual(manifest.content_scripts.map(entry => entry.js),
    [ordered ? ["ordered-preflight.js", "content.js"] : ["content.js"]]);
const files = {};
for (const name of Object.keys(receipt.files).sort()) {
    const bytes = await readFile(join(packaged, name));
    files[name] = createHash("sha256").update(bytes).digest("hex");
    assert.equal(files[name], receipt.files[name], `Packaged bytes differ for ${name}`);
}
// Every probe variant ships the audited UMD and its license, including variants that keep the UMD private.
assert.equal(files["darkreader.js"], auditedFiles["darkreader.js"], "Packaged UMD differs from the audited file");
assert.equal(files["DarkReader-LICENSE.txt"], auditedFiles.LICENSE, "Packaged license differs from the audited file");
// The iOS appex shares its resource directory with the executable and its Info.plist.
const scripts = (await readdir(packaged)).filter(name => /\.(?:m?js|html|json|txt)$/.test(name));
assert.deepEqual(scripts.sort(), Object.keys(files).sort());
const digest = createHash("sha256").update(JSON.stringify(files)).digest("hex");
assert.equal(digest, receipt.sha256);
console.log(`Verified ${variant} packaged resources: ${digest}`);
