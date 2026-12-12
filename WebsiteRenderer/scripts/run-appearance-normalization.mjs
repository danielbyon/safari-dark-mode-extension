import {mkdirSync} from "node:fs";
import {spawnSync} from "node:child_process";
import path from "node:path";
import {fileURLToPath} from "node:url";

/**
 * Runs the CoreGraphics pixel-normalization check on macOS.
 *
 * The check imports AppKit and WebKit. Other platforms report a skip and keep
 * running the JavaScript test suite.
 */
const packageDirectory = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const buildDirectory = path.join(packageDirectory, ".build");
const executable = path.join(buildDirectory, "appearance-normalization-regression");

if (process.platform !== "darwin") {
    console.log("Skipped pixel-normalization check: AppKit and WebKit require macOS.");
} else {
    mkdirSync(buildDirectory, {recursive: true});
    run("swiftc", [
        "-parse-as-library",
        "scripts/appearance-evidence.swift",
        "-o",
        executable,
    ]);
    run(executable, ["--verify-pixel-normalization"]);
}

function run(command, args) {
    const result = spawnSync(command, args, {
        cwd: packageDirectory,
        stdio: "inherit",
    });

    if (result.error) {
        throw result.error;
    }

    if (result.status !== 0) {
        process.exit(result.status ?? 1);
    }
}
