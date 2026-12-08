import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";
import { build } from "esbuild";

const directory = await mkdtemp(join(tmpdir(), "issue16-strict-csp-"));
try {
    const bundle = await build({
        entryPoints: ["src/native-appearance-monitor.ts"],
        bundle: true,
        format: "iife",
        globalName: "NativeAppearanceBundle",
        platform: "browser",
        target: "safari17",
        write: false,
    });
    const bundlePath = join(directory, "native-appearance.js");
    await writeFile(bundlePath, bundle.outputFiles[0].text);
    const controlPath = fileURLToPath(new URL("./StrictCSPBrowserControl.swift", import.meta.url));
    const control = spawnSync("swift", [controlPath, bundlePath], {
        cwd: process.cwd(),
        encoding: "utf8",
        timeout: 45_000,
    });
    if (control.stdout) process.stdout.write(control.stdout);
    if (control.stderr) process.stderr.write(control.stderr);
    if (control.error) throw control.error;
    const reportedFailure = /(?:control failed:|results did not meet|Timed out waiting)/i.test(control.stdout ?? "");
    if (control.status !== 0 || reportedFailure) {
        process.exitCode = control.status && control.status !== 0 ? control.status : 1;
    }
} finally {
    await rm(directory, { recursive: true, force: true });
}
