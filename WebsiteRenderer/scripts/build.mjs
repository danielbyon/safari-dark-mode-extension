import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {access, mkdir, mkdtemp, readFile, readdir, rm, symlink, writeFile} from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import {fileURLToPath} from "node:url";

const packageRoot = fileURLToPath(new URL("../", import.meta.url));
const outputRoot = path.join(packageRoot, ".build");
const sourceCacheRoot = path.join(outputRoot, "source-cache");
const sourceCommit = "16315ce11428af9350d8924cea09c4066725709d";
const upstreamTagCommit = "dbf2a1029131280d9dab21ed29f1dfdeb51a6cc7";
const upstreamPackageIntegrity = "sha512-h/gmS/KzY8HgmsgOSFh7ssJnsC5ymuhIwZqxksPKCS1K400OUJyjDPZN1L2YIrzX+oezhVUNnCDZPfmPUvdJNA==";
const historicalRendererSha256 = "837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13";
const sourcePatches = [
    ["rendering-restoration.source.patch", "ca14ce84b229e9b54a3e4c625cf0e378d28fc071562e54dc6dc75ca410d10c8f"],
    ["cssom-probe.source.patch", "2056a5d8708f7b6a955290bf569bb472d925776852201ca96155ee61888b877f"],
    ["native-dark.source.patch", "fd3a9df9804b3889a1888905610d201d213373926e90714c60a2adb058110b00"],
    ["proxy-restoration.source.patch", "8d6d8b8277a60df0e80a2a78249305bca1a2afd57afd1aa16f271ca4ef8a85e2"],
];
const candidatePatches = [
    "renderer-ownership-refresh.source.patch",
    "resource-authorization.source.patch",
    "appearance-adjustment-order.source.patch",
    "media-preservation-classification.source.patch",
];
const packageFiles = [
    ["main-world/inline-style-bridge.js", "main-world/inline-style-bridge.js"],
    ["isolated/inline-style-lease.mjs", "src/inline-style-lease.mjs"],
    ["isolated/applied-effect.mjs", "src/applied-effect.mjs"],
    ["isolated/appearance-renderer.mjs", "src/appearance-renderer.mjs"],
    ["vendor/DARK_READER_LICENSE.txt", "vendor/DARK_READER_LICENSE.txt"],
];
const hash = (bytes) => createHash("sha256").update(bytes).digest("hex");

function git(args, cwd, options = {}) {
    const output = execFileSync("git", args, {cwd, encoding: "utf8", ...options});
    return typeof output === "string" ? output.trim() : "";
}

async function ensureSourceCache() {
    await mkdir(path.dirname(sourceCacheRoot), {recursive: true});
    let currentCommit = null;
    try {
        currentCommit = git(["rev-parse", "HEAD"], sourceCacheRoot);
    } catch {
        await mkdir(sourceCacheRoot, {recursive: true});
        if ((await readdir(sourceCacheRoot)).length > 0) {
            throw new Error(`Source cache path is not an empty checkout: ${sourceCacheRoot}`);
        }
        git(["init", "--quiet"], sourceCacheRoot);
        git(["remote", "add", "origin", "https://github.com/darkreader/darkreader.git"], sourceCacheRoot);
        git(["fetch", "--depth=1", "origin", sourceCommit], sourceCacheRoot, {stdio: "inherit"});
        git(["checkout", "--quiet", "--detach", sourceCommit], sourceCacheRoot);
        currentCommit = git(["rev-parse", "HEAD"], sourceCacheRoot);
    }
    if (currentCommit !== sourceCommit) {
        throw new Error(`Pinned Dark Reader source commit mismatch: ${currentCommit}`);
    }

    const lockBytes = await readFile(path.join(sourceCacheRoot, "package-lock.json"));
    const lockSha256 = hash(lockBytes);
    const dependencyMarker = path.join(sourceCacheRoot, ".website-renderer-dependencies.json");
    let dependenciesMatch = false;
    try {
        const marker = JSON.parse(await readFile(dependencyMarker, "utf8"));
        await access(path.join(sourceCacheRoot, "node_modules/.bin/tsc"));
        dependenciesMatch = marker.sourceCommit === sourceCommit && marker.lockSha256 === lockSha256;
    } catch {
        dependenciesMatch = false;
    }
    if (!dependenciesMatch) {
        await rm(path.join(sourceCacheRoot, "node_modules"), {recursive: true, force: true});
        execFileSync("npm", ["ci"], {cwd: sourceCacheRoot, stdio: "inherit"});
        await writeFile(dependencyMarker, JSON.stringify({sourceCommit, lockSha256}) + "\n");
    }
    return lockSha256;
}

async function createSourceTree(name) {
    const workRoot = await mkdtemp(path.join(os.tmpdir(), `website-renderer-${name}-`));
    const archive = execFileSync("git", ["archive", "--format=tar", sourceCommit], {
        cwd: sourceCacheRoot,
        maxBuffer: 128 * 1024 * 1024,
    });
    execFileSync("tar", ["-xf", "-", "-C", workRoot], {
        input: archive,
        maxBuffer: 128 * 1024 * 1024,
    });
    await symlink(path.join(sourceCacheRoot, "node_modules"), path.join(workRoot, "node_modules"), "dir");
    return workRoot;
}

async function applyPatch(workRoot, name) {
    const patchPath = path.join(packageRoot, "vendor/patches", name);
    execFileSync("git", ["apply", "--no-index", "--whitespace=nowarn", patchPath], {cwd: workRoot});
    return hash(await readFile(patchPath));
}

async function buildRenderer(name, patches) {
    const workRoot = await createSourceTree(name);
    try {
        const patchHashes = {};
        for (const patch of patches) {
            patchHashes[patch] = await applyPatch(workRoot, patch);
        }
        execFileSync("npm", ["run", "api"], {cwd: workRoot, stdio: "inherit"});
        return {bytes: await readFile(path.join(workRoot, "darkreader.js")), patchHashes};
    } finally {
        await rm(workRoot, {recursive: true, force: true});
    }
}

await ensureSourceCache();
const historicalBuild = await buildRenderer("historical", sourcePatches.map(([name]) => name));
const historicalHash = hash(historicalBuild.bytes);
if (historicalHash !== historicalRendererSha256) {
    throw new Error(`Historical corrected renderer hash mismatch: ${historicalHash}`);
}

for (const [name, expectedHash] of sourcePatches) {
    if (historicalBuild.patchHashes[name] !== expectedHash) {
        throw new Error(`Historical source patch hash mismatch: ${name}`);
    }
}

const maintainedBuild = await buildRenderer("candidate", [
    ...sourcePatches.map(([name]) => name),
    ...candidatePatches,
]);
const renderer = maintainedBuild.bytes;
const rendererHash = hash(renderer);
const candidatePatchHashes = Object.fromEntries(candidatePatches.map((name) => [name, maintainedBuild.patchHashes[name]]));

for (const pathName of ["main-world", "isolated", "vendor"]) {
    await rm(path.join(outputRoot, pathName), {recursive: true, force: true});
}
await rm(path.join(outputRoot, "artifact-digests.json"), {force: true});
await mkdir(path.join(outputRoot, "vendor"), {recursive: true});
await writeFile(path.join(outputRoot, "vendor/darkreader.js"), renderer);

const outputDigests = {"vendor/darkreader.js": rendererHash};
for (const [outputPath, inputPath] of packageFiles) {
    const bytes = await readFile(path.join(packageRoot, inputPath));
    const destination = path.join(outputRoot, outputPath);
    await mkdir(path.dirname(destination), {recursive: true});
    await writeFile(destination, bytes);
    outputDigests[outputPath] = hash(bytes);
}

const candidateArtifactSha256 = hash(Object.entries(outputDigests)
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([name, digest]) => `${name}\0${digest}\n`)
    .join(""));
const provenance = {
    upstreamVersion: "4.9.135",
    upstreamTagCommit,
    upstreamPackageGitHead: sourceCommit,
    upstreamPackageIntegrity,
    upstreamPackageLockSha256: hash(await readFile(path.join(sourceCacheRoot, "package-lock.json"))),
    historicalCorrectedRendererSha256: historicalHash,
    historicalSourcePatchSha256: historicalBuild.patchHashes,
    maintainedRendererSha256: rendererHash,
    maintainedSourcePatchSha256: candidatePatchHashes,
    generatorSha256: hash(await readFile(new URL("./build.mjs", import.meta.url))),
    outputs: outputDigests,
    candidateArtifactSha256,
};
await writeFile(path.join(outputRoot, "artifact-digests.json"), JSON.stringify(provenance, null, 2) + "\n");
process.stdout.write(JSON.stringify(provenance, null, 2) + "\n");
