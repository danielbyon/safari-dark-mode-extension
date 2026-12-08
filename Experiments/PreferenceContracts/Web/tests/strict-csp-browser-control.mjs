import { access, mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";
import { build } from "esbuild";

const packageRoot = fileURLToPath(new URL("../", import.meta.url));
const repositoryRoot = resolve(packageRoot, "../../..");
const rendererRoot = join(repositoryRoot, "WebsiteRenderer");
const directory = await mkdtemp(join(tmpdir(), "renderer-strict-csp-"));
try {
    const rendererPath = join(rendererRoot, ".build/vendor/darkreader.js");
    const bridgePath = join(rendererRoot, "main-world/inline-style-bridge.js");
    await access(rendererPath);
    await access(bridgePath);

    const bundle = await build({
        entryPoints: [join(packageRoot, "tests/strict-csp-integration.mjs")],
        bundle: true,
        format: "iife",
        globalName: "StrictCSPIntegration",
        platform: "browser",
        target: "safari17",
        write: false,
    });
    const integrationPath = join(directory, "strict-csp-integration.js");
    await writeFile(integrationPath, bundle.outputFiles[0].text);
    const controlPath = fileURLToPath(new URL("./StrictCSPBrowserControl.swift", import.meta.url));
    const control = spawnSync("swift", [controlPath, rendererPath, integrationPath, bridgePath], {
        cwd: packageRoot,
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
