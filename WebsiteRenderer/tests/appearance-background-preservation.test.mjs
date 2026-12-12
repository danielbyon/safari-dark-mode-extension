import assert from "node:assert/strict";
import {execFileSync, spawnSync} from "node:child_process";
import path from "node:path";
import test, {before} from "node:test";
import {fileURLToPath} from "node:url";

const packageRoot = fileURLToPath(new URL("../", import.meta.url));
const executable = path.join(packageRoot, ".build/appearance-background-preservation");
const macOS = {skip: process.platform !== "darwin" ? "requires macOS AppKit and WebKit" : false};
const options = {cwd: packageRoot, encoding: "utf8", timeout: 20_000};

before(() => {
    if (macOS.skip) return;
    execFileSync("swiftc", [
        "-parse-as-library",
        "-framework", "AppKit",
        "-framework", "WebKit",
        "tests/appearance-background-preservation.swift",
        "-o", executable,
    ], {cwd: packageRoot, stdio: "pipe"});
});

test("a late watchdog cannot overwrite a successful capture or keep AppKit running", macOS, () => {
    const result = spawnSync(executable, ["--success-then-timeout"], options);
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stdout.trim(), "appearance-background-preservation: PASS");
    assert.doesNotMatch(result.stderr, /appearance-background-preservation: FAIL/);
});

test("the capture watchdog exits with one failure even if success arrives late", macOS, () => {
    const result = spawnSync(executable, ["--timeout-then-success"], options);
    assert.ifError(result.error);
    assert.equal(result.status, 1, result.stdout);
    assert.equal(result.stdout, "");
    assert.deepEqual(result.stderr.match(/appearance-background-preservation:.*/g), [
        "appearance-background-preservation: FAIL: WebKit did not finish the focused capture",
    ]);
});

test("zero image dimming preserves CSS background pixels in WebKit", macOS, () => {
    const output = execFileSync(executable, options);
    assert.match(output, /light-css-content-image: changed-pixels=0/);
    assert.match(output, /ambiguous-css-background: changed-pixels=0/);
    assert.match(output, /appearance-background-preservation: PASS/);
});
