import assert from "node:assert/strict";
import test from "node:test";
import { documentEligibility, NativeAccess } from "../src/activation.ts";
import { DocumentReceiver } from "../src/receiver.ts";

const active = { active: true, preview: false, useMyTheme: false };
const authority = {
    grant: "granted",
    access: { status: "valid", evidence: { validUntil: 1000 } },
    paused: false,
    nativeDark: false,
    topDocument: "top",
    navigation: 0,
};

test("a delayed usable entitlement cannot overtake a newer recognized revision with malformed evidence", () => {
    for (const malformed of [
        { status: "other" },
        { status: "valid" },
        { status: "valid", evidence: { validUntil: "unknown" } },
    ]) {
        const access = new NativeAccess();
        const grant = (revision) => ({
            version: 1,
            revision,
            status: "valid",
            evidence: { validUntil: 1000 },
        });
        assert.equal(access.observe(grant(4)), true);
        assert.equal(access.observe({ version: 1, revision: 6, ...malformed }), false);
        assert.equal(access.observe(grant(5)), false);
        access.bridgeFailed();
        assert.equal(
            documentEligibility(active, { ...authority, access: access.result }, 1),
            "access-unknown",
        );
        assert.equal(access.observe(grant(6)), true);
    }
});

test("permission withdrawal retires the old connection, and regrant needs a fresh policy read", () => {
    const old = {
        profile: "normal",
        privateBrowsing: false,
        tab: 4,
        frame: 0,
        document: "top",
        connection: "old",
    };
    const fresh = { ...old, connection: "fresh" };
    let grant = "granted";
    let rendering = false;
    const connect = (id) =>
        new DocumentReceiver(
            id,
            () => ({ ...authority, grant }),
            () => 1,
            () => {
                rendering = true;
                return () => {
                    rendering = false;
                };
            },
            () => {},
        );
    const message = (recipient, revision, policy) => ({
        recipient,
        revision,
        policy,
        topDocument: "top",
        navigation: 0,
    });
    const original = connect(old);
    original.deliver(message(old, 1, active));
    assert.equal(rendering, true);
    grant = "denied";
    original.refresh();
    assert.equal(rendering, false);
    grant = "granted";
    original.refresh();
    assert.equal(rendering, false);
    assert.equal(original.deliver(message(old, 3, active)), false);
    const replacement = connect(fresh);
    assert.equal(replacement.deliver(message(old, 3, active)), false);
    assert.equal(replacement.deliver(message(fresh, 3, { ...active, active: false })), true);
    assert.equal(rendering, false);
    assert.equal(replacement.deliver(message(fresh, 4, active)), true);
    assert.equal(rendering, true);
    replacement.disconnect();
});
