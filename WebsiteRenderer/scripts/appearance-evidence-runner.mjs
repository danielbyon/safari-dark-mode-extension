import {existsSync, mkdirSync, writeFileSync} from "node:fs";
import path from "node:path";

/** Records a failed host launch with its candidate while preserving a log the host wrote. */
export async function runWithCandidateFailureLog(operation, outputDirectory, candidate) {
    const runLog = path.join(outputDirectory, "run.log");
    try {
        return await operation();
    } catch (error) {
        if (!existsSync(runLog)) {
            mkdirSync(outputDirectory, {recursive: true});
            writeFileSync(runLog, `result=FAIL\ncandidate=${candidate}\nerror=${String(error)}\n`);
        }
        throw error;
    }
}
