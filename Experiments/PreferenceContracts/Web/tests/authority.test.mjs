import assert from "node:assert/strict";
import { runInNewContext } from "node:vm";
import test from "node:test";
import { documentEligibility, NativeAccess } from "../src/activation.ts";
import { deliverCommittedPreferences, DocumentReceiver } from "../src/receiver.ts";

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

test("unusable committed preferences cancel owned work and repaired Off authority stays inactive", async () => {
    const rendered = { active: false, applies: 0, releases: 0 };
    const address = (connection) => ({
        profile: "normal",
        privateBrowsing: false,
        tab: 4,
        frame: 0,
        document: "top",
        connection,
    });
    const connect = (connection, getAuthority = () => authority, now = () => 1, state = rendered) => new DocumentReceiver(
        address(connection),
        getAuthority,
        now,
        () => {
            state.active = true;
            state.applies += 1;
            return () => {
                state.active = false;
                state.releases += 1;
            };
        },
        () => {},
    );
    const deliver = (receiver, recipient, read, updates = {}) => deliverCommittedPreferences(receiver, {
        recipient,
        generation: 0,
        url: "https://books.example/",
        topDocument: "top",
        navigation: 0,
        systemDark: true,
        instant: new Date("2026-01-01T12:00:00Z"),
        timeZone: "UTC",
        ...updates,
    }, read);
    const valid = {
        revision: 1,
        records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
    };
    const receiver = connect("active");
    assert.equal(deliver(receiver, address("active"), { status: "committed", snapshot: valid }), true);
    assert.equal(rendered.active, true);

    let pendingSignal;
    const pending = receiver.readResource("https://books.example/image.png", () => true, (_url, signal) => {
        pendingSignal = signal;
        return new Promise((resolve) => signal.addEventListener("abort", () => resolve({ value: "late" }), { once: true }));
    });
    assert.ok(pendingSignal);

    const malformed = {
        revision: 2,
        records: [
            { scope: { kind: "device" }, fields: { activation: "off" } },
            { scope: { kind: "host", host: "books.example" }, fields: { background: "\uFEFF" } },
        ],
    };
    assert.equal(deliver(receiver, address("active"), { status: "committed", snapshot: malformed }), false);
    assert.equal(rendered.active, false);
    assert.equal(rendered.releases, 1);
    assert.equal(pendingSignal.aborted, true);
    assert.equal(await pending, undefined);

    const unavailable = connect("unavailable-read");
    assert.equal(deliver(unavailable, address("unavailable-read"), { status: "committed", snapshot: valid }), true);
    assert.equal(rendered.active, true);
    assert.equal(deliver(unavailable, address("unavailable-read"), { status: "unavailable" }), false);
    assert.equal(rendered.active, false);
    assert.equal(rendered.releases, 2);
    assert.equal(deliver(unavailable, address("unavailable-read"), { status: "committed", snapshot: valid }), false);

    const invalidContextState = { active: false, applies: 0, releases: 0 };
    const invalidContextReceiver = connect("invalid-context", () => authority, () => 1, invalidContextState);
    assert.equal(deliver(invalidContextReceiver, address("invalid-context"), { status: "committed", snapshot: valid }), true);
    let invalidContextSignal;
    const invalidContextRead = invalidContextReceiver.readResource(
        "https://books.example/image.png",
        () => true,
        (_url, signal) => {
            invalidContextSignal = signal;
            return new Promise((resolve) => signal.addEventListener("abort", () => resolve({ value: "late" }), { once: true }));
        },
    );
    const invalidSchedule = { revision: 2, records: [{ scope: { kind: "device" }, fields: { activation: "schedule" } }] };
    assert.equal(deliver(invalidContextReceiver, address("invalid-context"), { status: "committed", snapshot: invalidSchedule }, {
        generation: 1,
        timeZone: Symbol("invalid"),
        schedule: { weekdays: [4], start: 480, end: 540 },
    }), false);
    assert.equal(invalidContextState.active, false);
    assert.equal(invalidContextSignal.aborted, true);
    assert.equal(await invalidContextRead, undefined);

    let current = authority;
    const stale = connect("stale", () => current);
    assert.equal(deliver(stale, address("stale"), { status: "committed", snapshot: valid }), true);
    current = { ...authority, topDocument: "next", navigation: 1 };
    assert.equal(deliver(stale, address("stale"), { status: "committed", snapshot: valid }), false);
    assert.equal(rendered.active, false);
    assert.equal(rendered.releases, 3);

    const currentDecision = connect("current-revision");
    const latest = { revision: 4, records: [{ scope: { kind: "device" }, fields: { activation: "on" } }] };
    const older = { revision: 3, records: [{ scope: { kind: "device" }, fields: { activation: "off" } }] };
    assert.equal(deliver(currentDecision, address("current-revision"), { status: "committed", snapshot: latest }), true);
    assert.equal(deliver(currentDecision, address("current-revision"), { status: "committed", snapshot: older }), false);
    assert.equal(rendered.active, true);
    assert.equal(rendered.applies, 5);
    currentDecision.disconnect();
    assert.equal(rendered.active, false);

    let now = 1;
    const expiringAuthority = {
        ...authority,
        access: { status: "valid", evidence: { validUntil: 10 } },
    };
    const expiring = connect("expiring", () => expiringAuthority, () => now);
    const authorized = { revision: 5, records: [{ scope: { kind: "device" }, fields: { activation: "on" } }] };
    assert.equal(deliver(expiring, address("expiring"), { status: "committed", snapshot: authorized }), true);
    now = 10;
    assert.equal(deliver(expiring, address("expiring"), { status: "committed", snapshot: authorized }), false);
    assert.equal(rendered.active, false);

    const unknownStatus = connect("unknown-status");
    assert.equal(deliver(unknownStatus, address("unknown-status"), { status: "committed", snapshot: valid }), true);
    assert.equal(deliver(unknownStatus, address("unknown-status"), { status: "future" }), false);
    assert.equal(rendered.active, false);

    const repaired = connect("repaired");
    const off = { revision: 3, records: [{ scope: { kind: "device" }, fields: { activation: "off" } }] };
    assert.equal(deliver(repaired, address("repaired"), { status: "committed", snapshot: off }), true);
    assert.equal(rendered.active, false);
    assert.equal(rendered.applies, 7);

    const environmentState = { active: false, applies: 0, releases: 0 };
    const followsSystem = connect("follows-system", () => authority, () => 1, environmentState);
    const followSystem = { revision: 6, records: [{ scope: { kind: "device" }, fields: { activation: "follow-system" } }] };
    assert.equal(deliver(followsSystem, address("follows-system"), { status: "committed", snapshot: followSystem }, {
        generation: 1,
        systemDark: false,
    }), true);
    assert.equal(environmentState.active, false);
    assert.equal(deliver(followsSystem, address("follows-system"), { status: "committed", snapshot: followSystem }, {
        generation: 2,
        systemDark: true,
    }), true);
    assert.equal(environmentState.active, true);
    assert.equal(deliver(followsSystem, address("follows-system"), { status: "committed", snapshot: followSystem }, {
        generation: 1,
        systemDark: false,
    }), false);
    assert.equal(environmentState.active, true);
    followsSystem.disconnect();

    const scheduled = connect("scheduled", () => authority, () => 1, environmentState);
    const schedule = { revision: 7, records: [{ scope: { kind: "device" }, fields: { activation: "schedule" } }] };
    const scheduleContext = {
        schedule: { weekdays: [4], start: 480, end: 540 },
        systemDark: false,
        timeZone: "UTC",
    };
    assert.equal(deliver(scheduled, address("scheduled"), { status: "committed", snapshot: schedule }, {
        ...scheduleContext,
        generation: 1,
        instant: new Date("2026-01-01T07:59:00Z"),
    }), true);
    assert.equal(environmentState.active, false);
    assert.equal(deliver(scheduled, address("scheduled"), { status: "committed", snapshot: schedule }, {
        ...scheduleContext,
        generation: 2,
        instant: new Date("2026-01-01T08:00:00Z"),
    }), true);
    assert.equal(environmentState.active, true);
    assert.equal(deliver(scheduled, address("scheduled"), { status: "committed", snapshot: schedule }, {
        ...scheduleContext,
        generation: 1,
        instant: new Date("2026-01-01T07:59:00Z"),
    }), false);
    assert.equal(environmentState.active, true);
    scheduled.disconnect();
});

test("malformed delivery context and throwing authority retire existing effects", async () => {
    const address = (connection) => ({
        profile: "normal",
        privateBrowsing: false,
        tab: 4,
        frame: 0,
        document: "top",
        connection,
    });
    const context = (recipient, generation, updates = {}) => ({
        recipient,
        generation,
        url: "https://books.example/",
        topDocument: "top",
        navigation: 0,
        systemDark: true,
        instant: new Date("2026-01-01T12:00:00Z"),
        timeZone: "UTC",
        ...updates,
    });
    const create = (connection, state, getAuthority = () => authority) => new DocumentReceiver(
        address(connection),
        getAuthority,
        () => 1,
        () => {
            state.active = true;
            state.applies += 1;
            return () => {
                state.active = false;
                state.releases += 1;
            };
        },
        () => {},
    );
    const read = (snapshot) => ({ status: "committed", snapshot });
    const valid = { revision: 1, records: [{ scope: { kind: "device" }, fields: { activation: "on" } }] };

    const missingContextState = { active: false, applies: 0, releases: 0 };
    const missingContext = create("missing-context", missingContextState);
    const missingContextAddress = address("missing-context");
    assert.equal(deliverCommittedPreferences(missingContext, context(missingContextAddress, 0), read(valid)), true);
    assert.equal(deliverCommittedPreferences(missingContext, undefined, read(valid)), false);
    assert.equal(missingContextState.active, false);

    const crossRealmState = { active: false, applies: 0, releases: 0 };
    const crossRealm = create("cross-realm-date", crossRealmState);
    const crossRealmAddress = address("cross-realm-date");
    assert.equal(deliverCommittedPreferences(
        crossRealm,
        context(crossRealmAddress, 0, { instant: runInNewContext("new Date('2026-01-01T12:00:00Z')") }),
        read(valid),
    ), true);
    crossRealm.disconnect();

    const staleState = { active: false, applies: 0, releases: 0 };
    const staleReceiver = create("stale-generation", staleState);
    const staleAddress = address("stale-generation");
    const staleContext = context(staleAddress, 0);
    assert.equal(deliverCommittedPreferences(staleReceiver, staleContext, read(valid)), true);
    assert.equal(deliverCommittedPreferences(staleReceiver, staleContext, read(valid)), false);
    assert.equal(staleState.active, true);
    staleReceiver.disconnect();

    for (const [name, updates] of [
        ["empty-recipient", { recipient: {} }],
        ["missing-top-document", { topDocument: "" }],
        ["invalid-navigation", { navigation: -1 }],
    ]) {
        const state = { active: false, applies: 0, releases: 0 };
        const receiver = create(name, state);
        const recipient = address(name);
        assert.equal(deliverCommittedPreferences(receiver, context(recipient, 0), read(valid)), true);
        assert.equal(deliverCommittedPreferences(receiver, context(recipient, 1, updates), read(valid)), false);
        assert.equal(state.active, false);
    }

    const invalidSystemState = { active: false, applies: 0, releases: 0 };
    const invalidSystem = create("invalid-system", invalidSystemState);
    const invalidSystemAddress = address("invalid-system");
    assert.equal(deliverCommittedPreferences(invalidSystem, context(invalidSystemAddress, 0), read(valid)), true);
    const followSystem = { revision: 2, records: [{ scope: { kind: "device" }, fields: { activation: "follow-system" } }] };
    assert.equal(deliverCommittedPreferences(
        invalidSystem,
        context(invalidSystemAddress, 1, { systemDark: {} }),
        read(followSystem),
    ), false);
    assert.equal(invalidSystemState.active, false);

    const invalidScheduleState = { active: false, applies: 0, releases: 0 };
    const invalidSchedule = create("invalid-schedule", invalidScheduleState);
    const invalidScheduleAddress = address("invalid-schedule");
    assert.equal(deliverCommittedPreferences(
        invalidSchedule,
        context(invalidScheduleAddress, 0),
        read(valid),
    ), true);
    const scheduled = { revision: 2, records: [{ scope: { kind: "device" }, fields: { activation: "schedule" } }] };
    assert.equal(deliverCommittedPreferences(
        invalidSchedule,
        context(invalidScheduleAddress, 1, { schedule: { start: 0, end: 0, weekdays: [1] } }),
        read(scheduled),
    ), true);
    assert.equal(invalidScheduleState.active, false);

    const throwingState = { active: false, applies: 0, releases: 0 };
    let throwFromAuthority = false;
    let authorityCalls = 0;
    const throwing = create("throwing-authority", throwingState, () => {
        if (throwFromAuthority && ++authorityCalls === 4) throw new Error("authority unavailable");
        return authority;
    });
    const throwingAddress = address("throwing-authority");
    assert.equal(deliverCommittedPreferences(throwing, context(throwingAddress, 0), read(valid)), true);
    let pendingSignal;
    const pending = throwing.readResource("https://books.example/image.png", () => true, (_url, signal) => {
        pendingSignal = signal;
        return new Promise((resolve) => signal.addEventListener("abort", () => resolve({ value: "late" }), { once: true }));
    });
    throwFromAuthority = true;
    authorityCalls = 0;
    const next = { revision: 2, records: [{ scope: { kind: "device" }, fields: { activation: "on" } }] };
    assert.equal(deliverCommittedPreferences(throwing, context(throwingAddress, 1), read(next)), false);
    assert.equal(throwingState.active, false);
    assert.equal(pendingSignal.aborted, true);
    assert.equal(await pending, undefined);
});
