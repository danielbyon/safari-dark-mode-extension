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
            assert.equal(run.afterApply.fallback, enables > 0);
            assert.equal(run.afterApply.activeObservers, enables ? 2 : 1);
            assert.equal(run.end.fallback, revokedDuringAttempt);
            assert.equal(run.end.activeObservers, revokedDuringAttempt ? 2 : 1);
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
    const applied = revoked.events.findIndex(row => row.event === "render-effects" && row.source === "after-apply");
    const boundary = revoked.events.slice(attempt, applied + 1);
    assert.deepEqual(boundary.map(row => row.event), [
        "candidate-enable-attempt", "content-decision", "candidate-disabled", "ordinary-message",
        "render-effects", "candidate-enabled", "render-effects",
    ]);
    const [start, denial, disabled, echo, teardown, enabled, afterApply] = boundary;
    assert.deepEqual([start.revision, denial.revision, denial.enabled], [1, 2, false]);
    assert.deepEqual([disabled.enabled, echo.phase, teardown.source, teardown.eligible],
        [false, "after-disable", "after-teardown", false]);
    assert.deepEqual([enabled.revision, enabled.enabled, afterApply.eligible], [1, true, false]);
});
