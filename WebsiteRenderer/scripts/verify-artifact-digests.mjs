import {createHash} from "node:crypto";
import {lstat, readFile, realpath} from "node:fs/promises";
import path from "node:path";
import {fileURLToPath} from "node:url";

/**
 * Checks generated files against the manifest produced by `build.mjs`.
 * Fails when a file changed, is missing, or is outside the build directory.
 */
const packageRoot = fileURLToPath(new URL("../", import.meta.url));
const outputRoot = path.join(packageRoot, ".build");
const realOutputRoot = await realpath(outputRoot);
const manifestPath = path.join(outputRoot, "artifact-digests.json");
const hash = (bytes) => createHash("sha256").update(bytes).digest("hex");
const manifest = JSON.parse(await readFile(manifestPath, "utf8"));
const outputs = manifest.outputs;

if (!outputs || typeof outputs !== "object" || Array.isArray(outputs)) {
    throw new Error("Artifact digest manifest has no output map");
}

const entries = Object.entries(outputs);
if (entries.length === 0) {
    throw new Error("Artifact digest manifest contains no outputs");
}

for (const [relativePath, expectedDigest] of entries) {
    if (path.isAbsolute(relativePath) || !/^[a-f0-9]{64}$/.test(expectedDigest)) {
        throw new Error(`Invalid artifact digest entry: ${relativePath}`);
    }

    const artifactPath = path.resolve(outputRoot, relativePath);
    const pathFromRoot = path.relative(outputRoot, artifactPath);
    if (!pathFromRoot || pathFromRoot === ".." || pathFromRoot.startsWith(`..${path.sep}`) || path.isAbsolute(pathFromRoot)) {
        throw new Error(`Artifact path escapes the build directory: ${relativePath}`);
    }

    const realArtifactPath = await realpath(artifactPath);
    const realPathFromRoot = path.relative(realOutputRoot, realArtifactPath);
    if (!realPathFromRoot || realPathFromRoot === ".." || realPathFromRoot.startsWith(`..${path.sep}`) || path.isAbsolute(realPathFromRoot)) {
        throw new Error(`Artifact resolves outside the build directory: ${relativePath}`);
    }

    const artifactInfo = await lstat(artifactPath);
    if (!artifactInfo.isFile()) {
        throw new Error(`Generated artifact is not a regular file: ${relativePath}`);
    }

    const actualDigest = hash(await readFile(realArtifactPath));
    if (actualDigest !== expectedDigest) {
        throw new Error(`Generated artifact digest mismatch: ${relativePath}`);
    }
}

const aggregateDigest = hash(entries
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([name, digest]) => `${name}\0${digest}\n`)
    .join(""));
if (manifest.candidateArtifactSha256 !== aggregateDigest) {
    throw new Error("Candidate artifact digest does not match the output manifest");
}

process.stdout.write(`Verified ${entries.length} generated artifact files.\n`);
