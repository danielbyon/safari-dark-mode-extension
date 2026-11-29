import assert from "node:assert/strict";
import { test } from "node:test";
import { compareDeferred } from "../scripts/compare-deferred.mjs";

test("the private content bundle gates the audited factory on the latest locally observable decision", async t => {
    const {runs} = await compareDeferred();
    const cases = Object.fromEntries(runs.map(run => [run.scenario, run]));
    const zeroCalls = {factory: 0, registerFetch: 0, enable: 0, disable: 0, createProxyScript: 0};

    for (const run of runs) {
        await t.test(run.scenario, () => {
            assert.ok(run.connections >= 1);
            assert.deepEqual(run.initialReport, {type: "report", nativeDark: "light", systemDark: true, inputRevision: 1});
            assert.equal(run.atEntry.activeObservers, 1);
            assert.equal(run.atEntry.nativeListeners, 0);
            assert.equal(run.atEntry.sendReplaced, false);
            assert.equal(run.atEntry.addListenerReplaced, false);
            assert.equal(run.atEntry.registrations, 0);
            for (const state of [run.atEntry, run.afterDecision, run.afterApply, run.end]) {
                assert.equal(state.publicGlobal, false);
            }
            // A nested decision can finish its send before the older caller records its return.
            const sent = run.messages.map(({id, phase}) => ({id, phase, receiverCount: 1})).sort((a, b) => a.id - b.id);
            assert.deepEqual(run.received, sent);
            for (const message of run.messages) {
                const original = message.phase === "before-import";
                assert.deepEqual([message.returned, message.reply, message.replyReceiverCount],
                    original ? ["promise", "echoed", 1] : ["undefined", "unavailable", null]);
            }
            const revokedDuringAttempt = run.scenario === "revoked-during-enable-attempt";
            const enabledOnce = ["superseded-during-send", "pending-revocation", "new-dark-site-sheet"].includes(run.scenario) ||
                revokedDuringAttempt;
            const enables = run.scenario === "current" ? 2 : Number(enabledOnce);
            const initialized = enables > 0 || ["expired-before-register", "expired-before-apply"].includes(run.scenario);
            const registered = initialized && run.scenario !== "expired-before-register";
            assert.deepEqual(run.calls, {...zeroCalls, factory: Number(initialized), registerFetch: Number(registered),
                enable: enables, disable: enables});
            assert.equal(run.end.sendReplaced, initialized);
            assert.equal(run.end.addListenerReplaced, initialized);
            assert.equal(run.end.nativeListeners, Number(initialized));
            assert.equal(run.afterDecision.registrations, Number(registered));
            assert.equal(run.afterDecision.fallback, false);
            const remainsActive = enables > 0 && !revokedDuringAttempt;
            assert.equal(run.afterApply.fallback, remainsActive);
            assert.equal(run.afterApply.activeObservers, remainsActive ? 2 : 1);
            assert.equal(run.end.fallback, false);
            assert.equal(run.end.activeObservers, 1);
            assert.deepEqual(run.createdElements, initialized ? (enables ? ["div", "style"] : ["div"]) : []);
            const observed = event => run.events.filter(row => row.event === event);
            assert.deepEqual(observed("deferred-initialized").map(row => row.enabled), initialized ? [false] : []);
            assert.equal(observed("deferred-registered").length, Number(registered));
            assert.deepEqual(observed("candidate-enabled").map(row => row.enabled), Array(enables).fill(true));
            assert.deepEqual(observed("candidate-disabled").map(row => row.enabled), Array(enables).fill(false));
        });
    }

    const phases = run => run.messages.map(row => row.phase);
    assert.deepEqual(cases["never-authorized"].messages.map(({id, phase, timing}) => [id, phase, timing]), [
        [1, "before-import", "before denial"], [2, "before-import", "after denial"],
    ]);
    assert.deepEqual(phases(cases["obsolete-input"]), []);
    for (const scenario of ["delivered-revocation", "url-changed", "system-changed", "native-dark-changed", "disconnected"]) {
        assert.deepEqual(phases(cases[scenario]), ["before-import"]);
    }
    assert.equal(cases["url-changed"].connections, 2);
    const delivered = cases["delivered-revocation"], pending = cases["pending-revocation"];
    assert.equal(delivered.afterDecision.authority, "revoked");
    assert.equal(delivered.afterDecision.undelivered, false);
    assert.equal(pending.afterDecision.authority, "revoked");
    assert.equal(pending.afterDecision.undelivered, true);
    assert.equal(pending.end.undelivered, false);
    assert.deepEqual(phases(pending), ["before-import", "after-import", "after-disable"]);
    assert.deepEqual(phases(cases.current), [...phases(pending), "after-disable"]);
    const nested = cases["superseded-during-send"];
    assert.deepEqual(nested.received.map(row => row.phase), ["before-import", "before-import", "after-import", "after-disable"]);
    assert.deepEqual(nested.events.filter(row => row.event === "deferred-initialized").map(row => row.revision), [2]);
    assert.deepEqual(phases(cases["expired-before-register"]), ["before-import", "after-import"]);
    assert.deepEqual(phases(cases["expired-before-apply"]), ["before-import", "after-import"]);

    const addedSheet = cases["new-dark-site-sheet"];
    assert.deepEqual(addedSheet.siteSheets.rootColorSchemes, ["light", "dark"]);
    assert.deepEqual(addedSheet.siteSheets.reports, [addedSheet.initialReport]);
    assert.deepEqual(addedSheet.events.filter(row => row.event === "candidate-enabled").map(row => row.revision), [1]);

    const revoked = cases["revoked-during-enable-attempt"];
    assert.equal(revoked.afterNestedRevocation.authority, "revoked");
    assert.equal(revoked.afterNestedRevocation.fallback, false);
    assert.equal(revoked.afterNestedRevocation.activeObservers, 1);
    assert.equal(revoked.end.authority, "revoked");
    const attempt = revoked.events.findIndex(row => row.event === "candidate-enable-attempt");
    // Revocation changes authority during the synchronous enable call. Cleanup
    // runs as soon as that write returns, even if the engine briefly became active.
    const boundary = revoked.events.slice(attempt);
    const admission = boundary.filter(row => row.event === "content-decision");
    assert.deepEqual(admission.map(row => [row.revision, row.enabled]), [[2, false]]);
    const effects = boundary.filter(row => ["candidate-enable-attempt", "candidate-enabled", "candidate-disabled"].includes(row.event));
    assert.deepEqual(effects.map(row => row.event), ["candidate-enable-attempt", "candidate-enabled", "candidate-disabled"]);
    assert.deepEqual([effects[0].revision, effects[1].revision, effects[1].enabled, effects[2].enabled], [1, 1, true, false]);
    assert.ok(boundary.indexOf(effects[0]) < boundary.indexOf(admission[0]));
    assert.ok(boundary.indexOf(admission[0]) < boundary.indexOf(effects[1]));
    const teardown = boundary.findLast(row => row.event === "render-effects");
    assert.deepEqual([teardown?.source, teardown?.eligible], ["after-teardown", false]);
    assert.ok(boundary.indexOf(teardown) > boundary.indexOf(effects[2]));
    assert.equal(phases(revoked).at(-1), "after-disable");
});
