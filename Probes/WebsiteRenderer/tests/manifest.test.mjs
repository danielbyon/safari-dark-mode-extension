import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import path from "node:path";
import test from "node:test";
import {fileURLToPath} from "node:url";

const packageRoot = fileURLToPath(new URL("../", import.meta.url));
const manifest = JSON.parse(await readFile(path.join(packageRoot, "manifest.json"), "utf8"));

test("uses Manifest V3 with one loopback host permission and no optional API grants", () => {
    assert.equal(manifest.manifest_version, 3);
    assert.deepEqual(manifest.permissions, []);
    assert.deepEqual(manifest.host_permissions, ["http://localhost/*"]);
    assert.equal("background" in manifest, false);
});

test("loads the bridge before the renderer bundle on the fixture path", () => {
    assert.deepEqual(manifest.content_scripts[0], {
        matches: ["http://localhost/fixture.html", "http://localhost/fixture-csp.html"],
        js: ["scripts/message-bridge.js", "vendor/darkreader.js"],
        run_at: "document_idle",
    });
});

test("loads the synthetic preview only on its separate fixture path", () => {
    assert.deepEqual(manifest.content_scripts[1], {
        matches: ["http://localhost/preview-fixture.html"],
        js: ["scripts/message-bridge.js", "vendor/darkreader.js", "scripts/preview-eligibility-fixture.js"],
        run_at: "document_idle",
    });
});

test("limits page-world CSSOM observation to the strict CSP fixture", () => {
    assert.deepEqual(manifest.content_scripts.filter((script) => script.world === "MAIN"), [{
        matches: ["http://localhost/fixture-csp.html"],
        js: ["scripts/cssom-notifier.js"],
        run_at: "document_start",
        world: "MAIN",
    }]);
});

test("provides a popup and excludes the ungranted control host", () => {
    assert.equal(manifest.action.default_popup, "popup/popup.html");
    assert.equal(manifest.host_permissions.includes("<all_urls>"), false);
    assert.equal(JSON.stringify(manifest).includes("127.0.0.1"), false);
});

test("first-party scripts use direct tab messaging without resource fetching", async () => {
    const bridge = await readFile(path.join(packageRoot, "scripts/message-bridge.js"), "utf8");
    const popup = await readFile(path.join(packageRoot, "scripts/popup.js"), "utf8");

    assert.doesNotMatch(bridge + popup, /runtime\.sendMessage|setFetchMethod|\bfetch\s*\(/);
});
