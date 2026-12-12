import assert from "node:assert/strict";
import {execFileSync} from "node:child_process";
import path from "node:path";
import test from "node:test";
import {fileURLToPath} from "node:url";

const packageRoot = fileURLToPath(new URL("../", import.meta.url));
const executable = path.join(packageRoot, ".build/appearance-background-preservation");
const nativeWebKitUnavailable = process.platform !== "darwin";

test("zero image dimming preserves CSS background pixels in WebKit", {
    skip: nativeWebKitUnavailable ? "requires macOS AppKit and WebKit" : false,
}, () => {
    execFileSync("swiftc", [
        "-parse-as-library",
        "-framework", "AppKit",
        "-framework", "WebKit",
        "tests/appearance-background-preservation.swift",
        "-o", executable,
    ], {cwd: packageRoot, stdio: "pipe"});

    const output = execFileSync(executable, {
        cwd: packageRoot,
        encoding: "utf8",
        timeout: 20_000,
    });
    assert.match(output, /light-css-content-image: changed-pixels=0/);
    assert.match(output, /ambiguous-css-background: changed-pixels=0/);
    assert.match(output, /appearance-background-preservation: PASS/);
});
