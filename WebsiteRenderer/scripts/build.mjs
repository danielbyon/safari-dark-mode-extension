import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {mkdir, mkdtemp, readFile, rm, writeFile} from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import {fileURLToPath} from "node:url";
import {readAdaptedRenderer} from "./adapted-renderer.mjs";

const packageRoot = fileURLToPath(new URL("../", import.meta.url));
const outputRoot = path.join(packageRoot, ".build");
const hash = (bytes) => createHash("sha256").update(bytes).digest("hex");
const files = [
    ["main-world/inline-style-bridge.js", "main-world/inline-style-bridge.js"],
    ["isolated/inline-style-lease.mjs", "src/inline-style-lease.mjs"],
    ["isolated/applied-effect.mjs", "src/applied-effect.mjs"],
    ["vendor/DARK_READER_LICENSE.txt", "vendor/DARK_READER_LICENSE.txt"],
];

const correctedRenderer = await readAdaptedRenderer({proxyRestoration: true});
const correctedRendererHash = hash(correctedRenderer);
if (correctedRendererHash !== "837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13") {
    throw new Error(`Historical corrected renderer hash mismatch: ${correctedRendererHash}`);
}
const candidatePatchPath = path.join(packageRoot, "vendor/patches/adopted-sheets-lifecycle.bundle.patch");
const candidatePatchHash = hash(await readFile(candidatePatchPath));
const scratch = await mkdtemp(path.join(os.tmpdir(), "website-renderer-adaptation-"));
let renderer;
try {
    const sourcePath = path.join(scratch, "darkreader.js");
    await writeFile(sourcePath, correctedRenderer.toString("utf8").replaceAll("\r\n", "\n"));
    execFileSync("git", ["apply", "--no-index", "--whitespace=nowarn", candidatePatchPath], {cwd: scratch});
    renderer = Buffer.from((await readFile(sourcePath, "utf8")).replaceAll("\n", "\r\n"));
} finally {
    await rm(scratch, {recursive: true, force: true});
}
const rendererHash = hash(renderer);

await rm(outputRoot, {recursive: true, force: true});
await mkdir(outputRoot, {recursive: true});
await mkdir(path.join(outputRoot, "vendor"), {recursive: true});
await writeFile(path.join(outputRoot, "vendor/darkreader.js"), renderer);

const outputDigests = {"vendor/darkreader.js": rendererHash};
for (const [outputPath, inputPath] of files) {
    const bytes = await readFile(path.join(packageRoot, inputPath));
    const destination = path.join(outputRoot, outputPath);
    await mkdir(path.dirname(destination), {recursive: true});
    await writeFile(destination, bytes);
    outputDigests[outputPath] = hash(bytes);
}

const artifactIdentity = hash(Object.entries(outputDigests)
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([name, digest]) => `${name}\0${digest}\n`)
    .join(""));
const provenance = {
    upstreamVersion: "4.9.135",
    correctedRendererSha256: correctedRendererHash,
    maintainedRendererSha256: rendererHash,
    candidatePatchSha256: candidatePatchHash,
    adaptationGeneratorSha256: hash(await readFile(new URL("./adapted-renderer.mjs", import.meta.url))),
    outputs: outputDigests,
    candidateArtifactSha256: artifactIdentity,
};
await writeFile(path.join(outputRoot, "artifact-digests.json"), JSON.stringify(provenance, null, 2) + "\n");
process.stdout.write(JSON.stringify(provenance, null, 2) + "\n");
