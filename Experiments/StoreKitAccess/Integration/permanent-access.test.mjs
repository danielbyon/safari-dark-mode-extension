import assert from "node:assert/strict";
import test from "node:test";
import { documentEligibility, NativeAccess } from "../../PreferenceContracts/Web/src/activation.ts";
import { DocumentReceiver } from "../../PreferenceContracts/Web/src/receiver.ts";

const policy = { active: true, useMyTheme: false, preview: false };
const receiverID = {
    profile: "normal",
    privateBrowsing: false,
    tab: 8,
    frame: 0,
    document: "top-document",
    connection: "storekit-access-test",
};
let requestSequence = 0;

function observeAccess(access, reply, requestID = nextRequestID()) {
    assert.equal(access.beginRequest(requestID), true);
    return access.observe({ ...reply, requestID });
}

function nextRequestID() {
    requestSequence += 1;
    return `00000000-0000-4000-8000-${String(requestSequence).padStart(12, "0")}`;
}

test("permanent evidence without the approved validity discriminator fails closed", () => {
    const now = 100;
    const native = new NativeAccess();
    assert.equal(observeAccess(native, {
        version: 2,
        revision: 1,
        status: "valid",
        evidence: { validity: { kind: "nonExpiring", validUntil: 200 } },
    }), false);
    const permanentAccess = native.result;
    const authority = {
        grant: "granted",
        topLevelURL: "https://example.test/",
        paused: false,
        access: permanentAccess,
        nativeAppearance: "light",
        topDocument: "top-document",
        navigation: 1,
        editor: "preview-editor",
    };
    assert.equal(documentEligibility(policy, authority, now), "access-unknown");
    for (const [revision, requestedPolicy] of [
        [1, policy],
        [2, { active: false, useMyTheme: false, preview: true }],
    ]) {
        let applications = 0;
        const receiver = new DocumentReceiver(
            receiverID,
            () => authority,
            () => now,
            () => {
                applications += 1;
                return () => {};
            },
            () => {},
        );
        assert.equal(receiver.deliver({
            recipient: receiverID,
            policy: requestedPolicy,
            revision,
            topDocument: "top-document",
            navigation: 1,
            editor: requestedPolicy.preview ? "preview-editor" : undefined,
        }), true);
        assert.equal(applications, 0);
        receiver.disconnect();
    }
});

test("version two non-expiring evidence enables rendering without an expiry timer", () => {
    const now = Number.MAX_VALUE;
    const native = new NativeAccess();
    assert.equal(observeAccess(native, {
        version: 2,
        revision: 1,
        status: "valid",
        evidence: { validity: { kind: "nonExpiring" } },
    }), true);
    const authority = {
        grant: "granted",
        topLevelURL: "https://example.test/",
        paused: false,
        access: native.result,
        nativeAppearance: "light",
        topDocument: "top-document",
        navigation: 1,
        editor: "preview-editor",
    };
    assert.equal(documentEligibility(policy, authority, now), "active");

    let applications = 0;
    let releases = 0;
    let expiryTimers = 0;
    const receiver = new DocumentReceiver(
        receiverID,
        () => authority,
        () => now,
        () => {
            applications += 1;
            return () => { releases += 1; };
        },
        () => { expiryTimers += 1; },
    );
    const deliver = (revision, requestedPolicy) => receiver.deliver({
        recipient: receiverID,
        policy: requestedPolicy,
        revision,
        topDocument: "top-document",
        navigation: 1,
        editor: requestedPolicy.preview ? "preview-editor" : undefined,
    });

    assert.equal(deliver(1, policy), true);
    assert.equal(applications, 1);
    assert.equal(expiryTimers, 0);
    assert.equal(deliver(2, { active: false, useMyTheme: false, preview: true }), true);
    assert.equal(applications, 2);
    assert.equal(expiryTimers, 0);
    receiver.disconnect();
    assert.equal(releases, 2);
});

test("finite verified subscription evidence still enables and later releases rendering", () => {
    const now = 100;
    const authority = {
        grant: "granted",
        topLevelURL: "https://example.test/",
        paused: false,
        access: { status: "valid", evidence: { validity: { kind: "finite", validUntil: 200 } } },
        nativeAppearance: "light",
        topDocument: "top-document",
        navigation: 1,
    };
    let applications = 0;
    let releases = 0;
    const receiver = new DocumentReceiver(
        receiverID,
        () => authority,
        () => now,
        () => {
            applications += 1;
            return () => { releases += 1; };
        },
        () => {},
    );

    assert.equal(receiver.deliver({
        recipient: receiverID,
        policy,
        revision: 1,
        topDocument: "top-document",
        navigation: 1,
    }), true);
    assert.equal(applications, 1);
    receiver.disconnect();
    assert.equal(releases, 1);
});
