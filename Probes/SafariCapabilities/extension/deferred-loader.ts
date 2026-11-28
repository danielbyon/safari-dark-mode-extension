import { candidateErrorClass, type createCandidateLoader as historicalLoader } from "./candidate-loader.ts";
import type { Candidate } from "./renderer.ts";

declare function require(path: "darkreader/darkreader.js"): Candidate;

/** The offline bundle resolves this literal require to a private CommonJS factory. */
export const createCandidateLoader: typeof historicalLoader = ({register, trace, ordinary}) => {
    let candidate: Candidate | undefined;
    let failed = false;
    let registered = false;
    return {
        async load(revision, isCurrent) {
            if (failed || !isCurrent()) return false;
            try {
                if (!candidate) {
                    ordinary("before-import");
                    // Sending the echo can reenter the content script. Check its live inputs again.
                    if (!isCurrent()) return false;
                    candidate = require("darkreader/darkreader.js");
                    trace("deferred-initialized", {revision, enabled: candidate.isEnabled()});
                    ordinary("after-import");
                }
                if (!isCurrent()) return false;
                if (!registered) {
                    register(candidate);
                    registered = true;
                    trace("deferred-registered", {revision});
                }
                return true;
            } catch (error) {
                // A failed factory may already have replaced runtime methods in this world.
                failed = true;
                trace("deferred-failed", {revision, errorClass: candidateErrorClass(error)});
                return false;
            }
        },
        afterDisable() { ordinary("after-disable"); },
    };
};
