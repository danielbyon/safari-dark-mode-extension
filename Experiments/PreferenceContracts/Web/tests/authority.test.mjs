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

const deliveryFixture = () => {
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
    return { rendered, address, connect, deliver };
};

test("committed preference eligibility rejects unusable authority", async (t) => {
    await t.test("a malformed committed snapshot cancels rendering and pending work", async () => {
        const { rendered, address, connect, deliver } = deliveryFixture();
        const valid = {
            revision: 1,
            records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
        };
        const receiver = connect("malformed-snapshot");
        assert.equal(deliver(receiver, address("malformed-snapshot"), { status: "committed", snapshot: valid }), true);
        assert.equal(rendered.active, true);

        let pendingSignal;
        const pending = receiver.readResource("https://books.example/image.png", () => true, (_url, signal) => {
            pendingSignal = signal;
            return new Promise((resolve) => signal.addEventListener("abort", () => resolve({ value: "late" }), { once: true }));
        });
        const malformed = {
            revision: 2,
            records: [
                { scope: { kind: "device" }, fields: { activation: "off" } },
                { scope: { kind: "host", host: "books.example" }, fields: { background: "\uFEFF" } },
            ],
        };
        assert.equal(deliver(receiver, address("malformed-snapshot"), { status: "committed", snapshot: malformed }), false);
        assert.equal(rendered.active, false);
        assert.equal(rendered.releases, 1);
        assert.equal(pendingSignal.aborted, true);
        assert.equal(await pending, undefined);
    });

    await t.test("a committed malformed theme ID cannot enable Follow System", () => {
        const { rendered, address, connect, deliver } = deliveryFixture();
        const invalidThemeAndFollowSystem = {
            revision: 2,
            records: [
                { scope: { kind: "theme", themeID: "dusk\u0000extra" }, fields: { link: "#6f42c1" } },
                { scope: { kind: "device" }, fields: { activation: "follow-system" } },
            ],
        };
        const receiver = connect("invalid-theme-id");
        assert.equal(deliver(receiver, address("invalid-theme-id"), {
            status: "committed",
            snapshot: invalidThemeAndFollowSystem,
        }), false);
        assert.equal(rendered.active, false);
        assert.equal(rendered.applies, 0);
    });

    await t.test("a whitespace-only committed theme ID removes current effects and cancels pending work", async () => {
        const { rendered, address, connect, deliver } = deliveryFixture();
        const receiver = connect("blank-theme-id");
        const valid = {
            revision: 1,
            records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
        };
        assert.equal(deliver(receiver, address("blank-theme-id"), { status: "committed", snapshot: valid }), true);
        assert.equal(rendered.active, true);

        let pendingSignal;
        const pending = receiver.readResource("https://books.example/image.png", () => true, (_url, signal) => {
            pendingSignal = signal;
            return new Promise((resolve) => signal.addEventListener("abort", () => resolve({ value: "late" }), { once: true }));
        });
        const blankThemeWithFollowSystem = {
            revision: 2,
            records: [
                { scope: { kind: "theme", themeID: " \t\u00a0" }, fields: { link: "#6f42c1" } },
                { scope: { kind: "device" }, fields: { activation: "follow-system" } },
            ],
        };
        assert.equal(deliver(receiver, address("blank-theme-id"), {
            status: "committed",
            snapshot: blankThemeWithFollowSystem,
        }), false);
        assert.equal(rendered.active, false);
        assert.equal(rendered.applies, 1);
        assert.equal(rendered.releases, 1);
        assert.equal(pendingSignal.aborted, true);
        assert.equal(await pending, undefined);
    });

    await t.test("an unavailable authoritative read removes effects and blocks later delivery", () => {
        const { rendered, address, connect, deliver } = deliveryFixture();
        const valid = {
            revision: 1,
            records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
        };
        const receiver = connect("unavailable-read");
        assert.equal(deliver(receiver, address("unavailable-read"), { status: "committed", snapshot: valid }), true);
        assert.equal(rendered.active, true);
        assert.equal(deliver(receiver, address("unavailable-read"), { status: "unavailable" }), false);
        assert.equal(rendered.active, false);
        assert.equal(rendered.releases, 1);
        assert.equal(deliver(receiver, address("unavailable-read"), { status: "committed", snapshot: valid }), false);
    });

    await t.test("an invalid delivery context cancels pending work and removes effects", async () => {
        const { address, connect, deliver } = deliveryFixture();
        const state = { active: false, applies: 0, releases: 0 };
        const receiver = connect("invalid-context", () => authority, () => 1, state);
        const valid = {
            revision: 1,
            records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
        };
        assert.equal(deliver(receiver, address("invalid-context"), { status: "committed", snapshot: valid }), true);
        let pendingSignal;
        const pending = receiver.readResource(
            "https://books.example/image.png",
            () => true,
            (_url, signal) => {
                pendingSignal = signal;
                return new Promise((resolve) => signal.addEventListener("abort", () => resolve({ value: "late" }), { once: true }));
            },
        );
        const scheduled = {
            revision: 2,
            records: [{ scope: { kind: "device" }, fields: { activation: "schedule" } }],
        };
        assert.equal(deliver(receiver, address("invalid-context"), { status: "committed", snapshot: scheduled }, {
            generation: 1,
            timeZone: Symbol("invalid"),
            schedule: { weekdays: [4], start: 480, end: 540 },
        }), false);
        assert.equal(state.active, false);
        assert.equal(pendingSignal.aborted, true);
        assert.equal(await pending, undefined);
    });

    await t.test("a changed document authority removes the existing effect", () => {
        const { rendered, address, connect, deliver } = deliveryFixture();
        const valid = {
            revision: 1,
            records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
        };
        let current = authority;
        const receiver = connect("changed-document", () => current);
        assert.equal(deliver(receiver, address("changed-document"), { status: "committed", snapshot: valid }), true);
        current = { ...authority, topDocument: "next", navigation: 1 };
        assert.equal(deliver(receiver, address("changed-document"), { status: "committed", snapshot: valid }), false);
        assert.equal(rendered.active, false);
        assert.equal(rendered.releases, 1);
    });

    await t.test("expired access removes the existing effect", () => {
        const { rendered, address, connect, deliver } = deliveryFixture();
        let now = 1;
        const expiringAuthority = {
            ...authority,
            access: { status: "valid", evidence: { validUntil: 10 } },
        };
        const valid = {
            revision: 1,
            records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
        };
        const receiver = connect("expiring", () => expiringAuthority, () => now);
        assert.equal(deliver(receiver, address("expiring"), { status: "committed", snapshot: valid }), true);
        now = 10;
        assert.equal(deliver(receiver, address("expiring"), { status: "committed", snapshot: valid }), false);
        assert.equal(rendered.active, false);
    });

    await t.test("an unknown read status removes the existing effect", () => {
        const { rendered, address, connect, deliver } = deliveryFixture();
        const valid = {
            revision: 1,
            records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
        };
        const receiver = connect("unknown-status");
        assert.equal(deliver(receiver, address("unknown-status"), { status: "committed", snapshot: valid }), true);
        assert.equal(deliver(receiver, address("unknown-status"), { status: "future" }), false);
        assert.equal(rendered.active, false);
    });

    await t.test("an older snapshot cannot replace the current decision", () => {
        const { rendered, address, connect, deliver } = deliveryFixture();
        const receiver = connect("current-revision");
        const latest = { revision: 4, records: [{ scope: { kind: "device" }, fields: { activation: "on" } }] };
        const older = { revision: 3, records: [{ scope: { kind: "device" }, fields: { activation: "off" } }] };
        assert.equal(deliver(receiver, address("current-revision"), { status: "committed", snapshot: latest }), true);
        assert.equal(deliver(receiver, address("current-revision"), { status: "committed", snapshot: older }), false);
        assert.equal(rendered.active, true);
        receiver.disconnect();
        assert.equal(rendered.active, false);
    });

    await t.test("a committed Off rule stays inactive", () => {
        const { rendered, address, connect, deliver } = deliveryFixture();
        const receiver = connect("explicit-off");
        const off = { revision: 3, records: [{ scope: { kind: "device" }, fields: { activation: "off" } }] };
        assert.equal(deliver(receiver, address("explicit-off"), { status: "committed", snapshot: off }), true);
        assert.equal(rendered.active, false);
    });

    await t.test("Follow System reevaluates on system appearance changes", () => {
        const { address, connect, deliver } = deliveryFixture();
        const state = { active: false, applies: 0, releases: 0 };
        const receiver = connect("follows-system", () => authority, () => 1, state);
        const followSystem = {
            revision: 6,
            records: [{ scope: { kind: "device" }, fields: { activation: "follow-system" } }],
        };
        assert.equal(deliver(receiver, address("follows-system"), { status: "committed", snapshot: followSystem }, {
            generation: 1,
            systemDark: false,
        }), true);
        assert.equal(state.active, false);
        assert.equal(deliver(receiver, address("follows-system"), { status: "committed", snapshot: followSystem }, {
            generation: 2,
            systemDark: true,
        }), true);
        assert.equal(state.active, true);
        assert.equal(deliver(receiver, address("follows-system"), { status: "committed", snapshot: followSystem }, {
            generation: 1,
            systemDark: false,
        }), false);
        assert.equal(state.active, true);
        receiver.disconnect();
    });

    await t.test("scheduled activation follows its window and rejects stale generations", () => {
        const { address, connect, deliver } = deliveryFixture();
        const state = { active: false, applies: 0, releases: 0 };
        const receiver = connect("scheduled", () => authority, () => 1, state);
        const schedule = {
            revision: 7,
            records: [{ scope: { kind: "device" }, fields: { activation: "schedule" } }],
        };
        const scheduleContext = {
            schedule: { weekdays: [4], start: 480, end: 540 },
            systemDark: false,
            timeZone: "UTC",
        };
        assert.equal(deliver(receiver, address("scheduled"), { status: "committed", snapshot: schedule }, {
            ...scheduleContext,
            generation: 1,
            instant: new Date("2026-01-01T07:59:00Z"),
        }), true);
        assert.equal(state.active, false);
        assert.equal(deliver(receiver, address("scheduled"), { status: "committed", snapshot: schedule }, {
            ...scheduleContext,
            generation: 2,
            instant: new Date("2026-01-01T08:00:00Z"),
        }), true);
        assert.equal(state.active, true);
        assert.equal(deliver(receiver, address("scheduled"), { status: "committed", snapshot: schedule }, {
            ...scheduleContext,
            generation: 1,
            instant: new Date("2026-01-01T07:59:00Z"),
        }), false);
        assert.equal(state.active, true);
        receiver.disconnect();
    });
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
