import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {mkdtemp, readFile, rm, writeFile} from "node:fs/promises";
import os from "node:os";
import path from "node:path";
import {fileURLToPath} from "node:url";

const upstreamHash = "6bc5cb7bc3dd4014902a73898cfad95e07474755d64abbfe9e7bac02c2f59937";
const artifact = new URL("../vendor/darkreader.js", import.meta.url);
const patches = [
    ["rendering-restoration.bundle.patch", "3a1fbacacf96e4b1efef61c888a8d8975f2d837ae9a7032545e419da60806204"],
    ["cssom-probe.bundle.patch", "cb973311f6a8e6d18a5b47894f451b09f8dd84bfb3401f3ec05ef2dadafaf673"],
    ["native-dark.bundle.patch", "8aa65305c4622f401acb60d3d42228f6659eb66e570e5997ead233d58a930906"],
];

function verifyHash(bytes, expectedHash, artifactName) {
    const hash = createHash("sha256").update(bytes).digest("hex");
    if (hash !== expectedHash) {
        throw new Error(`${artifactName} hash mismatch: ${hash}`);
    }
}

export async function readAdaptedRenderer({proxyRestoration = false} = {}) {
    const upstream = await readFile(artifact);
    verifyHash(upstream, upstreamHash, "Audited Dark Reader");
    const scratch = await mkdtemp(path.join(os.tmpdir(), "darkreader-bundle-"));
    try {
        const file = path.join(scratch, "darkreader.js");
        // Apply each LF patch and verify the corresponding upstream-style CRLF artifact.
        await writeFile(file, upstream.toString("utf8").replaceAll("\r\n", "\n"));
        let adapted = upstream;
        const selectedPatches = proxyRestoration ? [...patches,
            ["proxy-restoration.bundle.patch", "837e8b048792634ab63a9d0ce721d8541179a2375eeb3cf05744dc14d15fcd13"],
        ] : patches;
        for (const [name, expectedHash] of selectedPatches) {
            const patch = fileURLToPath(new URL("../vendor/patches/" + name, import.meta.url));
            execFileSync("git", ["apply", "--no-index", "--whitespace=nowarn", patch], {cwd: scratch});
            adapted = Buffer.from((await readFile(file, "utf8")).replaceAll("\n", "\r\n"));
            verifyHash(adapted, expectedHash, name);
        }
        return adapted;
    } finally {
        await rm(scratch, {recursive: true, force: true});
    }
}
