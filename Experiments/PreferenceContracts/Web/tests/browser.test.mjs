import assert from "node:assert/strict";
import test from "node:test";
import { activationAt, documentEligibility, NativeAccess, TabOverrides } from "../src/activation.ts";
import { openPopup, UncertainDelivery } from "../src/popup.ts";
import { createRendererResourceLoader, DocumentReceiver } from "../src/receiver.ts";

let requestSequence = 0;

function observeAccess(access, reply, requestID = nextRequestID()) {
    assert.equal(access.beginRequest(requestID), true);
    return access.observe({ ...reply, requestID });
}

function nextRequestID() {
    requestSequence += 1;
    return `00000000-0000-4000-8000-${String(requestSequence).padStart(12, "0")}`;
}

const shared = { active: true, useMyTheme: false, preview: false };
const valid = { status: "valid", evidence: { validity: { kind: "finite", validUntil: 200 } } };
const validV1 = { status: "valid", evidence: { validUntil: 200 } };
const local = {
    grant: "granted",
    access: valid,
    paused: false,
    nativeAppearance: "light",
    topDocument: "first",
    navigation: 1,
    topLevelURL: "https://example.com/docs?q=1#top",
    editor: "open",
};
const id = {
    profile: "normal",
    privateBrowsing: false,
    tab: 1,
    frame: 0,
    document: "first",
    connection: "receiver",
};
const route = { extensionID: "extension", url: "safari-web-extension://example/popup.html" };
const host = { scope: { kind: "host", host: "example.com" }, expected: "host-instance" };
const page = { scope: { kind: "page", host: "example.com", path: "/docs" }, expected: "page-instance" };
const context = { ...id, navigation: 1, topURL: "https://example.com/docs?q=1#top" };
const now = () => 100;
const pending = () => Promise.withResolvers();
function receipt(command, revision) {
    return {
        version: 1,
        operationID: command.operationID,
        revision,
        scope: command.target.scope,
        incarnation: command.target.expected ?? "created",
    };
}

test("shared activation and each document's own appearance decide independently", () => {
    const tree = (policy, docs) => docs.map((doc) => documentEligibility(policy, { ...local, ...doc }, 100));
    assert.deepEqual(tree({ ...shared, active: false }, [{}, {}]), ["inactive", "inactive"]);
    assert.deepEqual(tree(shared, [{ nativeAppearance: "dark" }, {}]), ["native-dark", "active"]);
    assert.deepEqual(tree(shared, [{}, { nativeAppearance: "dark" }]), ["active", "native-dark"]);
    assert.deepEqual(tree(shared, [{}, { nativeAppearance: "dark" }, {}]), ["active", "native-dark", "active"]);
    assert.deepEqual(tree(shared, [{ nativeAppearance: "unknown" }, {}]), ["native-dark", "active"]);
    assert.deepEqual(tree(shared, [{}, { grant: "denied" }]), ["active", "permission"]);
    assert.deepEqual(tree({ ...shared, useMyTheme: true }, [{ nativeAppearance: "dark" }]), ["active"]);
    assert.deepEqual(tree({ ...shared, active: false, useMyTheme: true }, [{}]), ["inactive"]);
    const preview = { active: false, useMyTheme: false, preview: true };
    assert.deepEqual(
        tree(preview, [
            { nativeAppearance: "dark" },
            { grant: "unknown" },
            { access: { status: "inactive" } },
            { paused: true },
        ]),
        ["preview", "permission", "access-inactive", "paused"],
    );
});

test("native evidence bounds offline and refreshing access until expiry or confirmed revocation", () => {
    for (const status of ["unknown", "refreshing", "bridge-failure"]) {
        assert.equal(documentEligibility(shared, { ...local, access: { status } }, 199), "access-unknown");
        assert.equal(
            documentEligibility(shared, { ...local, access: { status, evidence: valid.evidence } }, 199),
            "active",
        );
        assert.equal(
            documentEligibility(shared, { ...local, access: { status, evidence: valid.evidence } }, 200),
            "access-unknown",
        );
    }
    assert.equal(
        documentEligibility(
            shared,
            { ...local, access: { status: "inactive", evidence: valid.evidence } },
            100,
        ),
        "access-inactive",
    );
    assert.equal(documentEligibility(shared, { ...local, paused: undefined }, 100), "paused");
    assert.equal(
        documentEligibility(shared, { ...local, access: { status: "valid" } }, 100),
        "access-unknown",
    );
});

test("overnight schedules, daylight saving, zone change and invalid input use current local time", () => {
    const schedule = { weekdays: [5], start: 1320, end: 420 };
    const active = (instant, zone = "UTC", spec = schedule) =>
        activationAt("schedule", false, new Date(instant), zone, spec);
    assert.equal(active("2026-01-02T22:00:00Z"), true);
    assert.equal(active("2026-01-03T06:59:59Z"), true);
    assert.equal(active("2026-01-03T07:00:00Z"), false);
    assert.equal(active("2026-01-02T22:00:00Z", "America/Los_Angeles"), false);
    const repeated = { weekdays: [0], start: 60, end: 120 };
    assert.equal(active("2026-11-01T08:30:00Z", "America/Los_Angeles", repeated), true);
    assert.equal(active("2026-11-01T09:30:00Z", "America/Los_Angeles", repeated), true);
    assert.equal(
        active("2026-03-08T10:00:00Z", "America/Los_Angeles", { weekdays: [0], start: 120, end: 180 }),
        false,
    );
    for (const invalid of [
        { ...schedule, end: 1320 },
        { ...schedule, start: -1 },
        { ...schedule, weekdays: [7] },
    ])
        assert.equal(active("2026-01-02T22:00:00Z", "UTC", invalid), false);
    assert.equal(activationAt("follow-system", true, new Date(), "UTC"), true);
    assert.equal(activationAt("on", false, new Date(), "UTC"), true);
    assert.equal(activationAt("off", true, new Date(), "UTC"), false);
});

test("tab overrides survive worker replacement and same host but not private peers, duplicates, restore or closure", () => {
    const memory = new Map();
    let tabs = new TabOverrides(memory);
    tabs.set(id, "example.com", true);
    tabs = new TabOverrides(memory);
    assert.equal(tabs.resolve(id, "example.com", false), true);
    assert.equal(tabs.resolve({ ...id, tab: 2 }, "example.com", false), false);
    assert.equal(tabs.resolve({ ...id, privateBrowsing: true }, "example.com", false), false);
    assert.equal(tabs.resolve({ ...id, profile: "other" }, "example.com", false), false);
    assert.equal(tabs.resolve(id, "other.example.com", false), false);
    assert.equal(tabs.resolve(id, "example.com", false), false);
    tabs.set(id, "example.com", false);
    tabs.forget(id);
    assert.equal(tabs.resolve(id, "example.com", true), true);
    assert.equal(memory.size, 0);
});

function editorFixture() {
    let current = { ...context };
    const sender = { id: route.extensionID, url: route.url };
    const editor = openPopup(sender, route, context, host, 4, () => current);
    assert.ok(editor);
    return {
        editor,
        sender,
        navigate: () => {
            current = { ...current, navigation: current.navigation + 1 };
        },
    };
}

test("page and content senders cannot open the mutation route", () => {
    for (const sender of [
        { id: route.extensionID, url: "https://example.com" },
        { id: "wrong", url: route.url },
        { id: route.extensionID, url: route.url, tab: { id: 1 } },
    ])
        assert.equal(
            openPopup(sender, route, context, host, 1, () => context),
            null,
        );
});

const trustedSender = { id: route.extensionID, url: route.url };
const tenant = {
    ...context,
    topURL: "https://reader.alice.github.io/Docs/%2F/intro?edition=2#page",
};
const tenantHost = { kind: "host", host: "reader.alice.github.io" };
const tenantPage = { kind: "page", host: tenantHost.host, path: "/Docs/%2F/intro" };
const tenantDomain = { kind: "domain", host: "alice.github.io", psl: "tldts-7.6.4" };
const tenantSection = { kind: "section", host: tenantHost.host, path: "/Docs/%2F" };
const ineligibleScopes = [
    { kind: "theme", themeID: "dusk" },
    { kind: "device" },
    { kind: "global" },
    { ...tenantDomain, host: "bob.github.io" },
    { ...tenantDomain, host: "github.io" },
    { ...tenantDomain, psl: "tldts-6.1.86" },
    { ...tenantHost, host: "reader.alice.github.io." },
    { ...tenantHost, host: "READER.alice.github.io" },
    { ...tenantHost, path: "/Docs" },
    { ...tenantPage, path: "/Docs/%2f/intro" },
    { ...tenantSection, path: "/Other" },
    { ...tenantSection, path: "/Docs/%2e%2e" },
    { ...tenantSection, path: "/Doc" },
];
const atTenant = (scope) =>
    openPopup(trustedSender, route, tenant, { scope, expected: null }, 4, () => tenant);

test("only canonical scopes covering the trusted top-level page can open a website editor", () => {
    for (const scope of ineligibleScopes) assert.equal(atTenant(scope), null, JSON.stringify(scope));
    for (const scope of [tenantDomain, tenantHost, tenantSection, tenantPage]) assert.ok(atTenant(scope));
    const elsewhere = { ...tenant, topURL: "https://bob.github.io/Docs" };
    for (const page of [
        elsewhere,
        null,
        { ...tenant, topURL: undefined },
        { ...tenant, document: "other" },
    ]) {
        assert.equal(
            openPopup(trustedSender, route, tenant, { scope: tenantHost, expected: null }, 4, () => page),
            null,
        );
    }
    const child = { ...tenant, frame: 1 };
    assert.equal(
        openPopup(trustedSender, route, child, { scope: tenantHost, expected: null }, 4, () => child),
        null,
    );
    for (const incomplete of [
        { ...tenant, navigation: -1 },
        { ...tenant, tab: undefined },
        { ...tenant, privateBrowsing: undefined },
    ]) {
        assert.equal(
            openPopup(
                trustedSender,
                route,
                incomplete,
                { scope: tenantHost, expected: null },
                4,
                () => incomplete,
            ),
            null,
        );
    }
});

test("a rejected retarget cannot redirect a website save or silently use the prior target", async () => {
    for (const scope of ineligibleScopes) {
        const editor = atTenant(tenantPage);
        editor.edit("link", "yellow");
        editor.retarget({ scope, expected: null, topURL: "https://bob.github.io/Other" });
        const result = await editor.save(
            "selected",
            async () => tenant,
            () => assert.fail("invalid website write"),
        );
        assert.equal(result.status, "stale", JSON.stringify(scope));
    }
});

test("an explicit website selection retains edited fields at each applicable scope", async () => {
    for (const scope of [tenantDomain, tenantHost, tenantSection, tenantPage]) {
        const editor = atTenant(tenantHost);
        editor.edit("link", "yellow");
        const target = { scope, expected: null };
        editor.retarget(target);
        assert.deepEqual(editor.draft, { link: "yellow" });
        const result = await editor.save(
            "selected",
            async () => tenant,
            async (command) => {
                assert.deepEqual(command.target, target);
                assert.deepEqual(command.edits, { link: "yellow" });
                return receipt(command, 5);
            },
        );
        assert.equal(result.status, "saved");
    }
});

test("stale draft reads discard edits before preview and returning to the old URL cannot revive them", async () => {
    for (const next of [
        { ...context, topURL: `${context.topURL}-changed` },
        { ...context, document: "replacement" },
        null,
    ]) {
        let current = context;
        const editor = openPopup(trustedSender, route, context, host, 4, () => current);
        editor.edit("link", "yellow");
        assert.deepEqual(editor.draft, { link: "yellow" });
        current = next;
        assert.deepEqual(editor.draft, {});
        current = context;
        editor.edit("link", "older-page");
        assert.deepEqual(editor.draft, {});
        assert.equal(
            (
                await editor.save(
                    "global",
                    async () => current,
                    () => assert.fail("stale default write"),
                )
            ).status,
            "stale",
        );
    }
});

test("navigation during lookup invalidates both save directions before an admitted command exists", async () => {
    for (const destination of ["selected", "global"]) {
        let current = context;
        const editor = openPopup(trustedSender, route, context, host, 4, () => current);
        editor.edit("link", "yellow");
        const lookup = pending();
        const work = editor.save(
            destination,
            () => lookup.promise,
            () => assert.fail("changed top-level URL"),
        );
        current = { ...context, topURL: `${context.topURL}-changed` };
        lookup.resolve(context);
        assert.equal((await work).status, "stale");
        current = context;
        assert.deepEqual(editor.draft, {});
    }
});

test("an unavailable browser lookup discards its draft", async () => {
    const { editor } = editorFixture();
    editor.edit("link", "yellow");
    const outcome = await editor.save(
        "selected",
        async () => {
            throw new Error("tab disappeared");
        },
        () => assert.fail("unverified write"),
    );
    assert.equal(outcome.status, "stale");
    assert.deepEqual(editor.draft, {});
});

const nextFragment = { ...context, topURL: `${context.topURL}-next`, navigation: context.navigation + 1 };

for (const destination of ["selected", "global"]) {
    for (const firstToReturn of ["earlier", "later"]) {
        test(`the ${firstToReturn} verification seeing a newer navigation blocks the pending ${destination} save`, async () => {
            const { editor } = editorFixture();
            const writes = [];
            const startSave = (action, link) => {
                editor.edit("link", link);
                const lookup = pending();
                const save = editor.save(action, () => lookup.promise, async (command) => {
                    writes.push(command.target.scope);
                    return receipt(command, 5);
                });
                return { lookup, save };
            };

            const earlier = startSave(destination === "selected" ? "global" : "selected", "blue");
            const later = startSave(destination, "yellow");
            const [moved, queued] = firstToReturn === "earlier"
                ? [earlier, later]
                : [later, earlier];
            moved.lookup.resolve(nextFragment);
            assert.equal((await moved.save).status, "stale");
            queued.lookup.resolve(context);
            const result = await queued.save;
            assert.deepEqual(writes, []);
            assert.equal(result.status, "stale");
            assert.deepEqual(editor.draft, {});
            editor.edit("link", "old page");
            assert.deepEqual(editor.draft, {});
        });
    }
}

test("a later navigation reported after admission closes the editor even when the URL has returned", async () => {
    const { editor } = editorFixture();
    const earlier = pending();
    editor.edit("link", "blue");
    const oldSave = editor.save("selected", () => earlier.promise, () => assert.fail("obsolete write"));
    editor.edit("link", "green");
    const sent = pending();
    const ack = pending();
    const admitted = editor.save("global", async () => context, (command) => {
        sent.resolve(command);
        return ack.promise;
    });
    const command = await sent.promise;
    editor.edit("link", "yellow");
    earlier.resolve({ ...context, navigation: context.navigation + 2 });
    assert.equal((await oldSave).status, "stale");
    assert.deepEqual(editor.draft, {});
    ack.resolve(receipt(command, 5));
    assert.equal((await admitted).status, "superseded");
    assert.deepEqual(command.target.scope, { kind: "global" });
    assert.deepEqual(command.edits, { link: "green" });
});

for (const [outcome, finish] of [
    ["missing result", (lookup) => lookup.resolve(null)],
    ["cancellation", (lookup) => lookup.reject(new Error("lookup cancelled"))],
    ["old document", (lookup) => lookup.resolve({ ...context, document: "previous-document" })],
    ["older navigation", (lookup) => lookup.resolve({ ...nextFragment, navigation: context.navigation - 1 })],
    ["same navigation with a different fragment", (lookup) => lookup.resolve({ ...nextFragment, navigation: context.navigation })],
    ["another profile", (lookup) => lookup.resolve({ ...nextFragment, profile: "other" })],
    ["private peer", (lookup) => lookup.resolve({ ...nextFragment, privateBrowsing: true })],
    ["another tab", (lookup) => lookup.resolve({ ...nextFragment, tab: 2 })],
    ["child frame", (lookup) => lookup.resolve({ ...nextFragment, frame: 1 })],
    ["previous document at a higher counter", (lookup) => lookup.resolve({ ...nextFragment, document: "previous" })],
    ["retired connection", (lookup) => lookup.resolve({ ...nextFragment, connection: "retired" })],
    ["malformed counter", (lookup) => lookup.resolve({ ...nextFragment, navigation: "2" })],
    ["incomplete observation", (lookup) => lookup.resolve({ ...nextFragment, topURL: null })],
]) {
    test(`an obsolete lookup's ${outcome} preserves edits made after a successful save`, async () => {
        const { editor } = editorFixture();
        editor.edit("link", "blue");
        const lookup = pending();
        const old = editor.save(
            "selected",
            () => lookup.promise,
            () => assert.fail("obsolete lookup admitted a write"),
        );
        editor.edit("link", "green");
        const saved = await editor.save(
            "selected",
            async () => context,
            async (command) => {
                assert.deepEqual(command.edits, { link: "green" });
                return receipt(command, 5);
            },
        );
        assert.equal(saved.status, "saved");
        editor.edit("link", "yellow");
        finish(lookup);
        assert.equal((await old).status, "stale");
        assert.equal(editor.revision, 5);
        assert.deepEqual(editor.draft, { link: "yellow" });
        const fresh = await editor.save(
            "selected",
            async () => context,
            async (command) => {
                assert.equal(command.baseRevision, 5);
                assert.deepEqual(command.edits, { link: "yellow" });
                return receipt(command, 6);
            },
        );
        assert.equal(fresh.status, "saved");
    });
}

test("current navigation invalidates a newer draft when an obsolete lookup returns", async () => {
    let current = context;
    const editor = openPopup(trustedSender, route, context, host, 4, () => current);
    const lookup = pending();
    editor.edit("link", "blue");
    const first = editor.save(
        "selected",
        () => lookup.promise,
        () => assert.fail("document replaced"),
    );
    editor.edit("link", "yellow");
    current = { ...context, document: "replacement" };
    lookup.resolve(context);
    assert.equal((await first).status, "stale");
    current = context;
    assert.deepEqual(editor.draft, {});
});

test("an admitted command survives navigation while its acknowledgement cannot restore the old preview", async () => {
    let current = context;
    const editor = openPopup(trustedSender, route, context, host, 4, () => current);
    editor.edit("link", "blue");
    const committed = pending();
    const acknowledgement = pending();
    const save = editor.save(
        "selected",
        async () => context,
        (command) => {
            committed.resolve(command);
            return acknowledgement.promise;
        },
    );
    const original = await committed.promise;
    current = { ...context, topURL: `${context.topURL}-other` };
    assert.deepEqual(editor.draft, {});
    acknowledgement.resolve(receipt(original, 5));
    assert.equal((await save).status, "superseded");
    assert.deepEqual(original.target, host);
    assert.deepEqual(original.edits, { link: "blue" });
    assert.equal(editor.revision, 4);
});

test("context loss before admission drops the draft without a write even on same-URL replacement", async () => {
    for (const change of ["dismiss", "navigate", "retarget", "replace", "url", "unavailable"]) {
        const { editor, navigate } = editorFixture();
        editor.edit("link", "yellow");
        const verification = pending();
        const writes = [];
        const save = editor.save(
            "selected",
            () => verification.promise,
            async (command) => {
                writes.push(command);
                return { revision: 5 };
            },
        );
        if (change === "dismiss") editor.dismiss();
        if (change === "navigate") navigate();
        if (change === "retarget") editor.retarget(page);
        verification.resolve(
            change === "replace"
                ? { ...context, document: "other" }
                : change === "url"
                  ? { ...context, topURL: "https://example.com/docs?q=2#top" }
                  : change === "unavailable"
                    ? null
                    : context,
        );
        assert.equal((await save).status, "stale");
        assert.deepEqual(writes, []);
        assert.deepEqual(editor.draft, change === "retarget" ? { link: "yellow" } : {}, change);
    }
});

test("admitted save has immutable original target and late acknowledgement preserves newer drafts", async () => {
    const { editor } = editorFixture();
    editor.edit("link", "yellow");
    const dispatched = pending();
    const ack = pending();
    const save = editor.save(
        "selected",
        async () => context,
        (command) => {
            dispatched.resolve(command);
            return ack.promise;
        },
    );
    const command = await dispatched.promise;
    assert.deepEqual(command.target, host);
    assert.deepEqual(command.edits, { link: "yellow" });
    assert.ok(Object.isFrozen(command.target.scope) && Object.isFrozen(command.edits));
    editor.retarget(page);
    editor.edit("link", "green");
    ack.resolve(receipt(command, 5));
    assert.equal((await save).status, "superseded");
    assert.deepEqual(editor.draft, { link: "green" });
});

test("Save as Default freezes the global target without an entitlement dependency, acknowledgements track revisions", async () => {
    const { editor } = editorFixture();
    editor.edit("link", null);
    let sent;
    const result = await editor.save(
        "global",
        async () => context,
        async (command) => {
            sent = command;
            return receipt(command, 5);
        },
    );
    assert.equal(result.status, "saved");
    assert.deepEqual(sent.target, { scope: { kind: "global" }, expected: "global" });
    assert.deepEqual(sent.edits, { link: null });
    assert.deepEqual(editor.draft, {});
    assert.equal(editor.revision, 5);
});

function receiverFixture() {
    let authority = { ...local };
    const effects = new Set(["website"]);
    let applications = 0;
    const receiver = new DocumentReceiver(
        id,
        () => authority,
        now,
        (reason) => {
            const handle = { reason, sequence: ++applications };
            handle.invalidateResource = () => {};
            handle.dispose = () => effects.delete(handle);
            effects.add(handle);
            return handle;
        },
        () => {},
    );
    const publish = (revision, policy = shared, recipient = id) =>
        receiver.deliver({
            revision,
            policy,
            recipient,
            topDocument: "first",
            navigation: 1,
            editor: policy.preview ? "open" : undefined,
        });
    return {
        receiver,
        publish,
        effects,
        setAuthority: (value) => {
            authority = { ...local, ...value };
        },
    };
}

function appearanceSource(initial = "unknown") {
    let current = initial;
    const subscriptions = new Set();
    return {
        current: () => current,
        subscriptions,
        observe(notify, signal) {
            const subscription = { notify, signal };
            subscriptions.add(subscription);
            const stop = () => subscriptions.delete(subscription);
            signal.addEventListener("abort", stop, { once: true });
            return stop;
        },
        change(value, notice) {
            current = value;
            for (const subscription of [...subscriptions]) subscription.notify(notice);
        },
    };
}

test("authorized dark and unknown documents stay observed without rendering and follow their own transitions", () => {
    const authority = { ...local, nativeAppearance: "light" };
    const appearance = appearanceSource("unknown");
    let applications = 0;
    let releases = 0;
    const receiver = new DocumentReceiver(
        id,
        () => authority,
        now,
        () => {
            applications += 1;
            return () => { releases += 1; };
        },
        () => {},
        { appearance },
    );
    const deliver = (revision, generation) => receiver.deliver({
        recipient: id,
        revision,
        generation,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    });

    assert.equal(deliver(1, 1), true);
    assert.equal(applications, 0);
    assert.equal(appearance.subscriptions.size, 1);
    appearance.change("dark");
    assert.equal(applications, 0);
    appearance.change("light");
    assert.equal(applications, 1);
    appearance.change("dark");
    assert.equal(applications, 1);
    assert.equal(releases, 1);
    appearance.change("light");
    assert.equal(applications, 2);
    receiver.disconnect();
    assert.equal(releases, 2);
    assert.equal(appearance.subscriptions.size, 0);
});

test("finite expiry, generation replacement, and renderer configuration retire appearance work", () => {
    let time = 100;
    let validUntil = 200;
    let rendererConfiguration = "first";
    const alarms = [];
    let applications = 0;
    let releases = 0;
    const appearance = appearanceSource("unknown");
    const receiver = new DocumentReceiver(
        id,
        () => ({
            ...local,
            nativeAppearance: "light",
            access: { status: "valid", evidence: { validity: { kind: "finite", validUntil } } },
        }),
        () => time,
        () => {
            applications += 1;
            return () => { releases += 1; };
        },
        (delay, wake, signal) => alarms.push({ delay, wake, signal }),
        { appearance, rendererConfiguration: () => rendererConfiguration },
    );
    const deliver = (generation) => receiver.deliver({
        recipient: id,
        revision: 4,
        generation,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    });

    assert.equal(deliver(1), true);
    assert.equal(appearance.subscriptions.size, 1);
    const firstSignal = [...appearance.subscriptions][0].signal;
    assert.equal(deliver(2), true);
    assert.equal(firstSignal.aborted, true);
    assert.equal(appearance.subscriptions.size, 1);
    time = 200;
    alarms.at(-1).wake();
    assert.equal(appearance.subscriptions.size, 0);
    assert.equal(applications, 0);

    validUntil = 400;
    rendererConfiguration = "second";
    assert.equal(deliver(3), true);
    assert.equal(applications, 0);
    appearance.change("light");
    assert.equal(applications, 1);
    rendererConfiguration = "third";
    receiver.refresh();
    assert.equal(releases, 1);
    assert.equal(appearance.subscriptions.size, 0);
    receiver.disconnect();
});

function startPendingResourceRead(receiver, url) {
    let signal;
    let markStarted;
    const started = new Promise((resolve) => { markStarted = resolve; });
    const result = receiver.readResource(url, () => true, (_url, requestSignal) => {
        signal = requestSignal;
        markStarted();
        return new Promise((resolve) => requestSignal.addEventListener("abort", () => resolve({ value: "late" }), {
            once: true,
        }));
    });
    return {result, started, get signal() { return signal; }};
}

test("stylesheet invalidation refreshes the active effect without cancelling its resource work", async () => {
    const appearance = appearanceSource("light");
    const stylesheet = {};
    const refreshes = [];
    let applications = 0;
    let disposals = 0;
    const receiver = new DocumentReceiver(
        id,
        () => ({ ...local, nativeAppearance: "light" }),
        now,
        () => {
            applications += 1;
            return {
                refresh(sheets) { refreshes.push(sheets ? [...sheets] : "all"); },
                dispose() { disposals += 1; },
            };
        },
        () => {},
        { appearance },
    );
    assert.equal(receiver.deliver({
        recipient: id,
        revision: 4,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);

    const pendingRead = startPendingResourceRead(receiver, "https://cdn.example.com/theme.css");
    await pendingRead.started;
    appearance.change("light", { kind: "stylesheets", sheets: [stylesheet] });

    assert.equal(applications, 1);
    assert.equal(disposals, 0);
    assert.equal(pendingRead.signal.aborted, false);
    assert.deepEqual(refreshes, [[stylesheet]]);

    receiver.disconnect();
    assert.equal(disposals, 1);
    assert.equal(pendingRead.signal.aborted, true);
    assert.equal(await pendingRead.result, undefined);
});

test("appearance reentrancy cannot apply a superseded decision or retire its newer effect", () => {
    let receiver;
    let reenter = true;
    const applications = [];
    const disposals = [];
    const appearance = {
        current() {
            if (reenter) {
                reenter = false;
                assert.equal(receiver.deliver({
                    recipient: id,
                    revision: 4,
                    generation: 2,
                    topDocument: "first",
                    navigation: 1,
                    editor: "preview-editor",
                    policy: { ...shared, preview: true },
                }), true);
            }
            return "light";
        },
        observe(_notify, signal) {
            const stop = () => {};
            signal.addEventListener("abort", stop, { once: true });
            return stop;
        },
    };
    receiver = new DocumentReceiver(
        id,
        () => ({ ...local, nativeAppearance: "light", editor: "preview-editor" }),
        now,
        (effect) => {
            applications.push(effect);
            return { refresh() {}, dispose() { disposals.push(effect); } };
        },
        () => {},
        { appearance },
    );

    assert.equal(receiver.deliver({
        recipient: id,
        revision: 4,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);
    assert.deepEqual(applications, ["preview"]);
    assert.deepEqual(disposals, []);

    receiver.disconnect();
    assert.deepEqual(disposals, ["preview"]);
});

test("authority revoked during appearance sampling cannot reapply a retired effect", () => {
    let currentAuthority = { ...local, nativeAppearance: "light" };
    let revokeDuringSample = false;
    let applications = 0;
    let disposals = 0;
    const appearance = {
        current() {
            if (revokeDuringSample) currentAuthority = { ...currentAuthority, grant: "denied" };
            return "light";
        },
        observe(_notify, signal) {
            const stop = () => {};
            signal.addEventListener("abort", stop, { once: true });
            return stop;
        },
    };
    const receiver = new DocumentReceiver(
        id,
        () => currentAuthority,
        now,
        () => {
            applications += 1;
            return { refresh() {}, dispose() { disposals += 1; } };
        },
        () => {},
        { appearance },
    );
    const decision = {
        recipient: id,
        revision: 4,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    };

    assert.equal(receiver.deliver(decision), true);
    assert.equal(applications, 1);
    assert.equal(disposals, 0);
    revokeDuringSample = true;
    receiver.refresh();
    assert.equal(applications, 1);
    assert.equal(disposals, 1);
    assert.equal(receiver.deliver({ ...decision, generation: 2 }), false);
});

test("applied effects schedule the authority deadline verified after application", () => {
    let validUntil = 300;
    const deadlines = [];
    const receiver = new DocumentReceiver(
        id,
        () => ({
            ...local,
            nativeAppearance: "light",
            access: { status: "valid", evidence: { validity: { kind: "finite", validUntil } } },
        }),
        () => 100,
        () => {
            validUntil = 200;
            return () => {};
        },
        (delay, wake, signal) => deadlines.push({ delay, wake, signal }),
    );

    assert.equal(receiver.deliver({
        recipient: id,
        revision: 4,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);
    assert.equal(deadlines.length, 1);
    assert.equal(deadlines[0].delay, 100);
    receiver.disconnect();
});

test("finite deadlines reschedule capped early wakes without retiring current work", async () => {
    const maximumTimerDelay = 2_147_483_647;
    let time = 100;
    const validUntil = time + maximumTimerDelay + 900;
    const alarms = [];
    const appearance = appearanceSource("light");
    let releases = 0;
    const receiver = new DocumentReceiver(
        id,
        () => ({
            ...local,
            nativeAppearance: "light",
            access: { status: "valid", evidence: { validity: { kind: "finite", validUntil } } },
        }),
        () => time,
        () => ({ refresh() {}, dispose() { releases += 1; } }),
        (delay, wake, signal) => alarms.push({
            delay: Math.min(maximumTimerDelay, Math.max(0, delay)),
            wake,
            signal,
        }),
        { appearance },
    );

    try {
        assert.equal(receiver.deliver({
            recipient: id,
            revision: 4,
            generation: 1,
            topDocument: "first",
            navigation: 1,
            policy: shared,
        }), true);
        const observationSignal = [...appearance.subscriptions][0].signal;
        const pendingRead = startPendingResourceRead(receiver, "https://cdn.example.com/theme.css");
        await pendingRead.started;
        assert.equal(alarms.length, 1);
        assert.equal(alarms[0].delay, maximumTimerDelay);

        time += maximumTimerDelay;
        alarms[0].wake();

        assert.equal(alarms.length, 2);
        assert.equal(alarms[1].delay, 900);
        assert.equal(alarms[0].signal.aborted, true);
        assert.equal(observationSignal.aborted, false);
        assert.equal(pendingRead.signal.aborted, false);
        assert.equal(releases, 0);
        assert.equal(appearance.subscriptions.size, 1);

        time = validUntil;
        alarms[1].wake();

        assert.equal(releases, 1);
        assert.equal(observationSignal.aborted, true);
        assert.equal(pendingRead.signal.aborted, true);
        assert.equal(appearance.subscriptions.size, 0);
        assert.equal(await pendingRead.result, undefined);
    } finally {
        receiver.disconnect();
    }
});

test("a resource read retires its effect after renderer configuration changes", async () => {
    let rendererConfiguration = "first";
    let activeEffect = false;
    let releases = 0;
    let reads = 0;
    const receiver = new DocumentReceiver(
        id,
        () => ({ ...local, nativeAppearance: "light" }),
        () => 100,
        () => {
            activeEffect = true;
            return () => {
                activeEffect = false;
                releases += 1;
            };
        },
        () => {},
        { rendererConfiguration: () => rendererConfiguration },
    );
    assert.equal(receiver.deliver({
        recipient: id,
        revision: 5,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);
    assert.equal(activeEffect, true);

    rendererConfiguration = "second";
    const result = await receiver.readResource(
        "https://books.example/image.png",
        () => true,
        async () => {
            reads += 1;
            return { value: "stale" };
        },
    );
    assert.equal(result, undefined);
    assert.equal(reads, 0);
    assert.equal(activeEffect, false);
    assert.equal(releases, 1);
    receiver.disconnect();
});

test("an untrusted appearance notice cannot grant rendering or resource access", async () => {
    let authority = { ...local, grant: "granted", nativeAppearance: "light" };
    const appearance = appearanceSource("dark");
    let applications = 0;
    let resourceReads = 0;
    const receiver = new DocumentReceiver(
        id,
        () => authority,
        now,
        () => {
            applications += 1;
            return () => {};
        },
        () => {},
        { appearance },
    );
    assert.equal(receiver.deliver({
        recipient: id,
        revision: 1,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);
    assert.equal(applications, 0);
    authority = { ...authority, grant: "denied" };
    appearance.change("light", { authority: "granted", access: "valid", resource: "https://example.com/x.css" });
    assert.equal(applications, 0);
    assert.equal(await receiver.readResource("https://example.com/x.css", () => {
        resourceReads += 1;
        return true;
    }, async () => ({ value: "css" })), undefined);
    assert.equal(resourceReads, 0);
    assert.equal(appearance.subscriptions.size, 0);
});

test("wrong and obsolete receiver decisions cannot apply to the current document or tear down its owned effect", () => {
    const { receiver, publish, effects, setAuthority } = receiverFixture();
    assert.equal(publish(1), true);
    for (const wrong of [
        { tab: 2 },
        { frame: 2 },
        { document: "replacement" },
        { connection: "old-worker" },
        { privateBrowsing: true },
    ])
        assert.equal(publish(99, { ...shared, active: false }, { ...id, ...wrong }), false);
    assert.equal(publish(1, { ...shared, active: false }), false);
    assert.equal(effects.size, 2);
    setAuthority({ nativeAppearance: "dark" });
    receiver.refresh();
    assert.deepEqual([...effects], ["website"]);
    assert.equal(publish(2, { ...shared, preview: true }), true);
    assert.equal([...effects][1].reason, "preview");
    receiver.disconnect();
    assert.equal(publish(3), false);
    assert.deepEqual([...effects], ["website"]);
});

test("every hop and resource requires fresh permission; delayed work is cancelled on revocation or replacement", async () => {
    const { receiver, publish, setAuthority } = receiverFixture();
    publish(1);
    const first = "https://example.com/base.css";
    const next = "https://cdn.example.com/import.css";
    const calls = [];
    const read = async (url) => {
        calls.push(url);
        return url === first ? { redirect: next } : { value: "allowed-css" };
    };
    assert.equal(await receiver.readResource(first, (url) => url === first, read), undefined);
    assert.deepEqual(calls, [first]);
    assert.equal(await receiver.readResource(first, () => true, read), "allowed-css");
    assert.deepEqual(calls, [first, first, next]);
    const gate = pending();
    const work = receiver.readResource(
        next,
        () => true,
        async () => gate.promise,
    );
    setAuthority({ grant: "denied" });
    receiver.refresh();
    gate.resolve({ value: "stale" });
    assert.equal(await work, undefined);
    const second = receiverFixture();
    second.publish(1);
    const late = pending();
    const afterDisconnect = second.receiver.readResource(
        next,
        () => true,
        async () => late.promise,
    );
    second.receiver.disconnect();
    late.resolve({ value: "stale" });
    assert.equal(await afterDisconnect, undefined);
});

test("resource reads await asynchronous permission checks before starting transport", async () => {
    const { receiver, publish } = receiverFixture();
    publish(1);
    const url = "https://cdn.example.com/theme.css";
    const permission = pending();
    const calls = [];
    const read = receiver.readResource(
        url,
        () => permission.promise,
        async (requestedURL) => {
            calls.push(requestedURL);
            return { value: "authorized-css" };
        },
    );

    assert.deepEqual(calls, []);
    permission.resolve(true);
    assert.equal(await read, "authorized-css");
    assert.deepEqual(calls, [url]);
});

test("renderer transport uses receiver authorization and rejects redirects before following them", async () => {
    const receiver = new DocumentReceiver(id, () => local, now, () => ({
        invalidateResource() {},
        dispose() {},
    }), () => {});
    assert.equal(receiver.deliver({
        recipient: id,
        revision: 1,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);
    const imageURL = "https://cdn.example/image.png";
    const calls = [];
    const loader = createRendererResourceLoader(receiver, {
        granted: async (url) => url === "https://cdn.example/theme.css" || url === imageURL,
        fetch: async (url, options) => {
            calls.push([url, options]);
            if (url === imageURL) {
                return new Response(new Uint8Array([0]), {
                    status: 200,
                    headers: {"Content-Type": "image/png"},
                });
            }
            return new Response("authorized stylesheet", {
                status: 200,
                headers: {"Content-Type": "text/css; charset=utf-8"},
            });
        },
    });
    const request = {
        url: "https://cdn.example/theme.css",
        responseType: "text",
        mimeType: "text/css",
        origin: "https://example.com",
    };

    assert.equal(await loader.authorize(request), true);
    assert.equal(await loader.fetch(request), "authorized stylesheet");
    assert.equal(calls.length, 1);
    assert.equal(calls[0][1].redirect, "error");
    assert.equal(calls[0][1].credentials, "omit");
    assert.equal(calls[0][1].cache, "no-store");
    assert.ok(calls[0][1].signal instanceof AbortSignal);
    const imageRequest = {
        url: imageURL,
        responseType: "data-url",
        mimeType: "image/png",
        origin: "https://example.com",
    };
    assert.equal(await loader.authorize(imageRequest), true);
    assert.equal(await loader.fetch(imageRequest), "data:image/png;base64,AA==");
    assert.equal(calls.length, 2);
    assert.equal(await loader.fetch({...request, url: "https://denied.example/theme.css"}), undefined);
    assert.equal(calls.length, 2);
    loader.dispose();
    receiver.disconnect();
});

test("renderer transport refuses oversized response bodies", async () => {
    const receiver = new DocumentReceiver(id, () => local, now, () => ({
        invalidateResource() {},
        dispose() {},
    }), () => {});
    assert.equal(receiver.deliver({
        recipient: id,
        revision: 1,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);
    let bodyCancelled = false;
    const body = new globalThis.ReadableStream({
        pull(controller) {
            controller.enqueue(new Uint8Array(1024 * 1024));
        },
        cancel() {
            bodyCancelled = true;
        },
    });
    const loader = createRendererResourceLoader(receiver, {
        granted: () => true,
        fetch: async () => new Response(body, {status: 200}),
    });

    let timer;
    const result = await Promise.race([loader.fetch({
        url: "https://cdn.example/large.txt",
        responseType: "text",
    }).then(() => "resolved", (error) => error.message), new Promise((resolve) => {
        timer = globalThis.setTimeout(() => resolve("timed out"), 1000);
    })]);
    globalThis.clearTimeout(timer);

    assert.equal(result, "Resource response exceeds 16 MiB");
    assert.equal(bodyCancelled, true);
    loader.dispose();
    receiver.disconnect();
});

test("resource-grant revocation cancels a stalled response-body read", async (t) => {
    const receiver = new DocumentReceiver(id, () => local, now, () => ({
        invalidateResource() {},
        dispose() {},
    }), () => {});
    assert.equal(receiver.deliver({
        recipient: id,
        revision: 1,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);

    const url = "https://cdn.example/stalled.txt";
    const readStarted = pending();
    let signal;
    let cancellations = 0;
    const reader = {
        read() {
            readStarted.resolve();
            return new Promise(() => {});
        },
        cancel() {
            cancellations++;
            return Promise.resolve();
        },
        releaseLock() {},
    };
    const loader = createRendererResourceLoader(receiver, {
        granted: () => true,
        fetch: async (_requestedURL, options) => {
            signal = options.signal;
            return {
                ok: true,
                status: 200,
                redirected: false,
                headers: {get: () => "text/plain"},
                body: {getReader: () => reader},
            };
        },
    });
    t.after(() => {
        loader.dispose();
        receiver.disconnect();
    });

    const read = loader.fetch({url, responseType: "text"});
    await readStarted.promise;
    receiver.resourceGrantChanged(url);
    assert.equal(signal.aborted, true);

    let timer;
    const result = await Promise.race([
        read,
        new Promise((resolve) => {
            timer = globalThis.setTimeout(() => resolve("stalled"), 1000);
        }),
    ]);
    globalThis.clearTimeout(timer);

    assert.equal(result, undefined);
    assert.equal(cancellations, 1);
});

test("disposing a renderer resource loader cancels and discards non-cooperative responses", async () => {
    const receiver = new DocumentReceiver(id, () => local, now, () => ({
        invalidateResource() {},
        dispose() {},
    }), () => {});
    assert.equal(receiver.deliver({
        recipient: id,
        revision: 1,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);
    const response = pending();
    const started = pending();
    const loader = createRendererResourceLoader(receiver, {
        granted: () => true,
        fetch: async (_url, options) => {
            started.resolve(options.signal);
            return response.promise;
        },
    });
    const request = {url: "https://cdn.example/image.png", responseType: "text"};
    const read = loader.fetch(request);

    const signal = await started.promise;
    loader.dispose();
    assert.equal(signal.aborted, true);
    response.resolve(new Response("late response", {status: 200}));
    assert.equal(await read, undefined);
    receiver.disconnect();
});

test("a rejected transport cannot escape after its receiver lifetime retires", async () => {
    const { receiver, publish } = receiverFixture();
    publish(1);
    const transport = pending();
    const started = pending();
    const read = receiver.readResource(
        "https://cdn.example.com/theme.css",
        () => true,
        async () => {
            started.resolve();
            return transport.promise;
        },
    );

    await started.promise;
    receiver.disconnect();
    transport.reject(new Error("late transport failure"));
    assert.equal(await read, undefined);
});

test("resource-grant changes cancel matching reads without retiring the document", async () => {
    const { receiver, publish, effects } = receiverFixture();
    publish(1);
    const first = "https://first.example/theme.css";
    const second = "https://second.example/theme.css";
    const firstReply = pending();
    const secondReply = pending();
    const firstStarted = pending();
    const secondStarted = pending();
    const firstRead = receiver.readResource(first, () => true, async (_url, signal) => {
        firstStarted.resolve(signal);
        return firstReply.promise;
    });
    const secondRead = receiver.readResource(second, () => true, async (_url, signal) => {
        secondStarted.resolve(signal);
        return secondReply.promise;
    });
    const [firstSignal, secondSignal] = await Promise.all([firstStarted.promise, secondStarted.promise]);
    const currentEffect = [...effects].find((effect) => effect !== "website");

    receiver.resourceGrantChanged(first);

    assert.equal(firstSignal.aborted, true);
    assert.equal(secondSignal.aborted, false);
    secondReply.resolve({ value: "still-authorized" });
    firstReply.resolve({ value: "stale" });
    assert.equal(await firstRead, undefined);
    assert.equal(await secondRead, "still-authorized");
    assert.equal(effects.has(currentEffect), true);
});

test("resource-grant changes invalidate renderer output for the affected origin", async () => {
    const origin = "https://cdn.example.com";
    const invalidations = [];
    const receiver = new DocumentReceiver(
        id,
        () => local,
        now,
        () => ({
            invalidateResource(value) { invalidations.push(value); },
            dispose() {},
        }),
        () => {},
    );
    assert.equal(receiver.deliver({
        recipient: id,
        revision: 1,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);

    receiver.resourceGrantChanged(`${origin}/theme.css`);

    assert.deepEqual(invalidations, [origin]);
    assert.equal(await receiver.readResource(`${origin}/still-allowed.css`, () => true, async () => ({
        value: "document remains eligible",
    })), "document remains eligible");
    receiver.disconnect();
});

test("a rejected renderer resource invalidation disconnects the receiver", async () => {
    const origin = "https://cdn.example.com";
    let disposed = false;
    let transportCalls = 0;
    const receiver = new DocumentReceiver(
        id,
        () => local,
        now,
        () => ({
            invalidateResource() { return false; },
            dispose() { disposed = true; },
        }),
        () => {},
    );
    assert.equal(receiver.deliver({
        recipient: id,
        revision: 1,
        generation: 1,
        topDocument: "first",
        navigation: 1,
        policy: shared,
    }), true);

    receiver.resourceGrantChanged(`${origin}/theme.css`);

    assert.equal(disposed, true);
    assert.equal(await receiver.readResource(`${origin}/still-allowed.css`, () => true, async () => {
        transportCalls++;
        return { value: "must not load after invalidation failure" };
    }), undefined);
    assert.equal(transportCalls, 0);
});

test("a grant result superseded by resource revocation cannot start transport", async () => {
    const { receiver, publish } = receiverFixture();
    publish(1);
    const url = "https://cdn.example.com/theme.css";
    const queried = pending();
    const permission = pending();
    const calls = [];
    const read = receiver.readResource(url, () => {
        queried.resolve();
        return permission.promise;
    }, async (requestedURL) => {
        calls.push(requestedURL);
        return { value: "stale" };
    });

    await queried.promise;
    receiver.resourceGrantChanged(url);
    permission.resolve(true);

    assert.equal(await read, undefined);
    assert.deepEqual(calls, []);
});

test("access refresh cannot resurrect a superseded native grant or invent a validity period", () => {
    const cache = new NativeAccess();
    assert.equal(observeAccess(cache, { version: 1, revision: 4, ...validV1 }), true);
    cache.bridgeFailed();
    assert.equal(documentEligibility(shared, { ...local, access: cache.result }, 199), "active");
    assert.equal(documentEligibility(shared, { ...local, access: cache.result }, 200), "access-unknown");
    assert.equal(observeAccess(cache, { version: 1, revision: 5, status: "inactive" }), true);
    assert.equal(observeAccess(cache, { version: 1, revision: 4, ...valid }), false);
    assert.equal(observeAccess(cache, { version: 1, revision: 5, ...valid }), false);
    assert.equal(documentEligibility(shared, { ...local, access: cache.result }, 100), "access-unknown");
    assert.equal(observeAccess(cache, { version: 4, revision: 99, ...validV1 }), false);
    assert.equal(observeAccess(cache, { version: 1, revision: 100, status: "refreshing" }), true);
    assert.equal(documentEligibility(shared, { ...local, access: cache.result }, 100), "access-unknown");
});

test("only the matching acknowledgement completes a save and uncertain delivery retries the exact admitted command", async () => {
    const { editor } = editorFixture();
    editor.edit("link", "blue");
    const wrong = await editor.save(
        "selected",
        async () => context,
        async () => ({ version: 1, operationID: "other", revision: 12 }),
    );
    assert.equal(wrong.status, "unverified");
    assert.deepEqual(editor.draft, { link: "blue" });
    const calls = [];
    const saved = await editor.save(
        "selected",
        async () => context,
        async (command) => {
            calls.push(command);
            if (calls.length === 1) throw new UncertainDelivery("reply lost");
            return receipt(command, 6);
        },
    );
    assert.equal(saved.status, "saved");
    assert.equal(calls.length, 2);
    assert.equal(calls[0], calls[1]);
});

test("navigation or dismissal invalidates document preview and only a newly bound decision may restore saved behavior", () => {
    const { receiver, publish, effects, setAuthority } = receiverFixture();
    publish(1, { ...shared, active: false, preview: true });
    assert.equal([...effects][1].reason, "preview");
    receiver.refresh();
    assert.equal([...effects][1].reason, "preview");
    setAuthority({ navigation: 2 });
    receiver.refresh();
    assert.deepEqual([...effects], ["website"]);
    publish(2, { ...shared, preview: true });
    assert.deepEqual([...effects], ["website"]);
    setAuthority({ editor: undefined });
    receiver.refresh();
    assert.deepEqual([...effects], ["website"]);
    assert.equal(publish(3, shared), true);
    assert.equal([...effects][1].reason, "active");
});

test("reentrant denial disposes the superseded effect once without touching site-owned state", () => {
    const effects = new Set(["site"]);
    let grant = "granted";
    let receiver;
    receiver = new DocumentReceiver(
        id,
        () => ({ ...local, grant }),
        now,
        () => {
            effects.add("owned");
            grant = "denied";
            receiver.refresh();
            return () => effects.delete("owned");
        },
    );
    receiver.deliver({ revision: 1, recipient: id, topDocument: "first", navigation: 1, policy: shared });
    assert.deepEqual([...effects], ["site"]);
});

test("transport errors remain distinguishable from permission rejection and cycles never consume response data", async () => {
    const { receiver, publish } = receiverFixture();
    publish(1);
    await assert.rejects(
        receiver.readResource(
            "https://example.com/a",
            () => true,
            async () => {
                throw new Error("transport unavailable");
            },
        ),
        /transport unavailable/,
    );
    assert.equal(
        await receiver.readResource(
            "https://example.com/a",
            () => true,
            async () => ({ redirect: "/a" }),
        ),
        undefined,
    );
    assert.equal(
        await receiver.readResource(
            "not a URL",
            () => true,
            async () => assert.fail("invalid request"),
        ),
        undefined,
    );
});

test("a second click shares the outstanding save identity and an unverified reply can be reconciled", async () => {
    const { editor } = editorFixture();
    editor.edit("link", "blue");
    const ready = pending();
    const gate = pending();
    const first = editor.save(
        "selected",
        async () => context,
        async (command) => {
            ready.resolve(command);
            return gate.promise;
        },
    );
    const original = await ready.promise;
    const unwanted = () => assert.fail("duplicate command admitted");
    assert.equal((await editor.save("selected", async () => context, unwanted)).status, "pending");
    gate.resolve({ version: 2, operationID: original.operationID, revision: 7 });
    assert.equal((await first).status, "unverified");
    const retry = await editor.save(
        "selected",
        async () => context,
        async (command) => {
            assert.equal(command, original);
            return receipt(command, 7);
        },
    );
    assert.equal(retry.status, "saved");
});

test("a fresh identical native read can recover from an unsupported reply but bridge failure cannot revive it", () => {
    const cache = new NativeAccess();
    const established = { version: 1, revision: 3, ...validV1 };
    observeAccess(cache, established);
    observeAccess(cache, { ...established, version: 4, revision: 4 });
    cache.bridgeFailed();
    assert.equal(documentEligibility(shared, { ...local, access: cache.result }, 100), "access-unknown");
    assert.equal(observeAccess(cache, established), false);
    assert.equal(observeAccess(cache, { ...established, revision: 4 }), false);
    assert.equal(observeAccess(cache, { ...established, revision: 5 }), true);
    assert.equal(documentEligibility(shared, { ...local, access: cache.result }, 100), "active");
});

test("a receipt for a different scope cannot clear the current draft", async () => {
    const { editor } = editorFixture();
    editor.edit("link", "purple");
    const result = await editor.save(
        "selected",
        async () => context,
        async (command) => ({ ...receipt(command, 10), scope: page.scope }),
    );
    assert.equal(result.status, "unverified");
    assert.deepEqual(editor.draft, { link: "purple" });
});

test("a delayed navigation decision cannot replace current work or consume its revision", () => {
    const { receiver, effects, publish } = receiverFixture();
    publish(1);
    const owned = [...effects][1];
    assert.equal(
        receiver.deliver({
            revision: 20,
            recipient: id,
            topDocument: "first",
            navigation: 0,
            policy: shared,
        }),
        false,
    );
    assert.deepEqual([...effects], ["website", owned]);
    assert.equal(publish(2), true);
});

test("conflicting native evidence at the same revision blocks use until a newer result arrives", () => {
    const cache = new NativeAccess();
    const grant = { version: 1, revision: 8, ...validV1 };
    observeAccess(cache, grant);
    observeAccess(cache, { version: 1, revision: 8, status: "inactive" });
    cache.bridgeFailed();
    assert.notEqual(documentEligibility(shared, { ...local, access: cache.result }, 100), "active");
    assert.equal(observeAccess(cache, grant), false);
    assert.equal(observeAccess(cache, { ...grant, revision: 9 }), true);
});

test("invalid schedule input leaves scheduled rendering off", () => {
    const instant = new Date("2026-12-02T23:00:00Z");
    for (const weekdays of [undefined, false, "3"]) {
        assert.equal(
            activationAt("schedule", false, instant, "UTC", { weekdays, start: 0, end: 1439 }),
            false,
        );
    }
    const schedule = { weekdays: [3], start: 0, end: 1439 };
    assert.equal(activationAt("schedule", false, instant, "invalid zone", schedule), false);
    assert.equal(activationAt("schedule", false, new Date(NaN), "UTC", schedule), false);
});

test("withdrawal at an earlier redirect hop invalidates the pending result", async () => {
    const { receiver, publish } = receiverFixture();
    publish(1);
    const first = "https://first.example/input.css";
    const last = "https://last.example/output.css";
    const permitted = new Set([first, last]);
    const entered = pending();
    const answer = pending();
    const result = receiver.readResource(
        first,
        (url) => permitted.has(url),
        async (url) => {
            if (url === first) return { redirect: last };
            entered.resolve();
            return answer.promise;
        },
    );
    await entered.promise;
    permitted.delete(first);
    answer.resolve({ value: "obsolete" });
    assert.equal(await result, undefined);
});

test("a grant revoked after authorization cannot start a non-cooperative transport", async () => {
    const {receiver, publish} = receiverFixture();
    publish(1);
    const address = "https://resource.example/theme.css";
    const authorization = pending();
    let transportCalls = 0;
    const result = receiver.readResource(
        address,
        () => authorization.promise,
        async () => {
            transportCalls++;
            return {value: "obsolete"};
        },
    );

    authorization.resolve(true);
    queueMicrotask(() => receiver.resourceGrantChanged(address));

    assert.equal(await result, undefined);
    assert.equal(transportCalls, 0);
});

function grantThenRevokeBeforeCallerResumes(receiver, address) {
    queueMicrotask(() => queueMicrotask(() => receiver.resourceGrantChanged(address)));
    return Promise.resolve(true);
}

test("authorization is rechecked after its final epoch check before delivery", async () => {
    const {receiver, publish} = receiverFixture();
    publish(1);
    const address = "https://resource.example/theme.css";
    const loader = createRendererResourceLoader(receiver, {
        granted: () => grantThenRevokeBeforeCallerResumes(receiver, address),
    });

    const authorized = await loader.authorize({url: address, responseType: "text"});
    assert.equal(authorized, false);
    loader.dispose();
});

test("a resource value is rechecked after its final epoch check before delivery", async () => {
    const {receiver, publish} = receiverFixture();
    publish(1);
    const address = "https://resource.example/theme.css";
    let grantChecks = 0;
    let transportCalls = 0;
    const result = receiver.readResource(
        address,
        () => {
            grantChecks++;
            if (grantChecks !== 2) return true;
            return grantThenRevokeBeforeCallerResumes(receiver, address);
        },
        async () => {
            transportCalls++;
            return {value: "obsolete"};
        },
    );

    assert.equal(await result, undefined);
    assert.equal(grantChecks, 2);
    assert.equal(transportCalls, 1);
});

test("a renderer loader drops a resource value revoked before caller delivery", async () => {
    const {receiver, publish} = receiverFixture();
    publish(1);
    const address = "https://resource.example/theme.css";
    let grantChecks = 0;
    let transportCalls = 0;
    const loader = createRendererResourceLoader(receiver, {
        granted: () => {
            grantChecks++;
            return grantChecks === 2 ? grantThenRevokeBeforeCallerResumes(receiver, address) : true;
        },
        fetch: async () => {
            transportCalls++;
            return new Response("obsolete", {status: 200});
        },
    });

    const result = await loader.fetch({url: address, responseType: "text"});

    assert.equal(result, undefined);
    assert.equal(grantChecks, 2);
    assert.equal(transportCalls, 1);
    loader.dispose();
});

test("the final multi-hop check revalidates every visited origin before returning", async () => {
    const {receiver, publish} = receiverFixture();
    publish(1);
    const first = "https://first.example/input.css";
    const last = "https://last.example/output.css";
    const finalCheckEntered = pending();
    const finalAnswer = pending();
    let lastGrantChecks = 0;
    let transportCalls = 0;
    const result = receiver.readResource(
        first,
        (url) => {
            if (url === last && ++lastGrantChecks === 2) {
                finalCheckEntered.resolve();
                return finalAnswer.promise;
            }
            return true;
        },
        async (url) => {
            transportCalls++;
            return url === first ? {redirect: last} : {value: "obsolete"};
        },
    );

    await finalCheckEntered.promise;
    finalAnswer.resolve(true);
    queueMicrotask(() => receiver.resourceGrantChanged(first));

    assert.equal(await result, undefined);
    assert.equal(transportCalls, 2);
});

test("a disposed resource loader cannot authorize after its grant check resolves", async () => {
    const {receiver, publish} = receiverFixture();
    publish(1);
    const entered = pending();
    const authorization = pending();
    const loader = createRendererResourceLoader(receiver, {
        granted: () => {
            entered.resolve();
            return authorization.promise;
        },
        fetch: async () => new Response("obsolete"),
    });
    const result = loader.authorize({
        url: "https://resource.example/theme.css",
        responseType: "text",
    });

    await entered.promise;
    loader.dispose();
    authorization.resolve(true);

    assert.equal(await result, false);
});

test("a loader created for a superseded decision cannot use the replacement receiver work", async () => {
    const {receiver, publish} = receiverFixture();
    publish(1);
    let transportCalls = 0;
    const loader = createRendererResourceLoader(receiver, {
        granted: () => true,
        fetch: async () => {
            transportCalls++;
            return new Response("obsolete");
        },
    });
    publish(2);
    const request = {
        url: "https://resource.example/theme.css",
        responseType: "text",
    };

    const authorized = await loader.authorize(request);
    const fetched = await loader.fetch(request);

    assert.equal(authorized, false);
    assert.equal(fetched, undefined);
    assert.equal(transportCalls, 0);
    loader.dispose();
});

test("an idle receiver restores owned effects and cancels pending work at native expiry", () => {
    let time = 100;
    let alarm;
    let active = false;
    const receiver = new DocumentReceiver(
        id,
        () => local,
        () => time,
        () => {
            active = true;
            return () => {
                active = false;
            };
        },
        (delay, wake, signal) => {
            alarm = { delay, wake, signal };
        },
    );
    receiver.deliver({ revision: 1, recipient: id, topDocument: "first", navigation: 1, policy: shared });
    assert.equal(active, true);
    assert.equal(alarm.delay, 100);
    time = 205;
    alarm.wake();
    assert.equal(active, false);
    assert.equal(alarm.signal.aborted, true);
});

test("observed path, search, fragment, SPA and same-URL document replacement invalidate the editor", async () => {
    const { TopNavigation } = await import("../src/popup.ts");
    const original = "https://example.com/read";
    for (const [document, address] of [
        ["first", `${original}/chapter`],
        ["first", `${original}?page=2`],
        ["first", `${original}#note`],
        ["first", "https://example.com/app/state"],
        ["new-document", original],
    ]) {
        const navigation = new TopNavigation();
        let page = { ...context, topURL: original, navigation: navigation.observe("first", original) };
        const editor = openPopup({ id: route.extensionID, url: route.url }, route, page, host, 4, () => page);
        editor.edit("link", "yellow");
        assert.equal(navigation.observe("first", original), page.navigation);
        page = { ...page, document, topURL: address, navigation: navigation.observe(document, address) };
        assert.deepEqual(editor.draft, {});
        assert.equal(
            (
                await editor.save(
                    "selected",
                    async () => page,
                    () => assert.fail("stale write"),
                )
            ).status,
            "stale",
        );
    }
});
