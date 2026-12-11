import assert from "node:assert/strict";
import test from "node:test";
import {mkdtempSync, readFileSync, rmSync, writeFileSync} from "node:fs";
import {tmpdir} from "node:os";
import path from "node:path";
import {runWithCandidateFailureLog} from "../scripts/appearance-evidence-runner.mjs";

function makeOutputDirectory() {
    return mkdtempSync(path.join(tmpdir(), "appearance-evidence-"));
}

test("records a candidate-bound failure when the host launch throws", async () => {
    const outputDirectory = makeOutputDirectory();
    try {
        await assert.rejects(
            runWithCandidateFailureLog(async () => { throw new Error("open failed"); }, outputDirectory, "candidate-sha"),
            /open failed/,
        );
        assert.equal(
            readFileSync(path.join(outputDirectory, "run.log"), "utf8"),
            "result=FAIL\ncandidate=candidate-sha\nerror=Error: open failed\n",
        );
    } finally {
        rmSync(outputDirectory, {recursive: true, force: true});
    }
});

test("preserves a failure log already written by the host", async () => {
    const outputDirectory = makeOutputDirectory();
    const runLog = path.join(outputDirectory, "run.log");
    const hostLog = "result=FAIL\ncandidate=candidate-sha\nerror=host failure\n";
    try {
        writeFileSync(runLog, hostLog);
        await assert.rejects(
            runWithCandidateFailureLog(async () => { throw new Error("open failed"); }, outputDirectory, "candidate-sha"),
            /open failed/,
        );
        assert.equal(readFileSync(runLog, "utf8"), hostLog);
    } finally {
        rmSync(outputDirectory, {recursive: true, force: true});
    }
});
