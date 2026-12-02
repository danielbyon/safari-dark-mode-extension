import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import {readFile} from "node:fs/promises";
import path from "node:path";
import test from "node:test";
import {fileURLToPath} from "node:url";

const packageRoot = fileURLToPath(new URL("../", import.meta.url));
const expectedHash = "6bc5cb7bc3dd4014902a73898cfad95e07474755d64abbfe9e7bac02c2f59937";

test("keeps the audited Dark Reader UMD bundle unchanged and licensed", async () => {
    const bundle = await readFile(path.join(packageRoot, "vendor/darkreader.js"));
    const license = await readFile(path.join(packageRoot, "vendor/DARK_READER_LICENSE.txt"), "utf8");
    const actualHash = createHash("sha256").update(bundle).digest("hex");

    assert.equal(actualHash, expectedHash);
    assert.match(license, /MIT License/);
});
