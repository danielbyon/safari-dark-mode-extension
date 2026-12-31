import assert from "node:assert/strict";
import { runInNewContext } from "node:vm";
import test from "node:test";
import { documentAuthorityFailure, documentEligibility, NativeAccess } from "../src/activation.ts";
import { deliverCommittedPreferences, DocumentReceiver } from "../src/receiver.ts";

const active = { active: true, preview: false, useMyTheme: false };
const authority = {
    grant: "granted",
    access: { status: "valid", evidence: { validity: { kind: "finite", validUntil: 1000 } } },
    paused: false,
    nativeAppearance: "light",
    topDocument: "top",
    navigation: 0,
    topLevelURL: "https://books.example/",
};
let requestSequence = 0;

test("document authority checks do not depend on a synthetic page policy", () => {
    assert.equal(documentAuthorityFailure(authority, 1), undefined);
    assert.equal(
        documentAuthorityFailure({
            ...authority,
            access: { status: "valid", evidence: { validity: { kind: "finite", validUntil: 1 } } },
        }, 1),
        "access-unknown",
    );
});

function observeAccess(access, reply, requestID = nextRequestID()) {
    assert.equal(access.beginRequest(requestID), true);
    return access.observe({ ...reply, requestID });
}

function nextRequestID() {
    requestSequence += 1;
    return `00000000-0000-4000-8000-${String(requestSequence).padStart(12, "0")}`;
}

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

test("ordinary activation preserves dark and unknown native appearances", () => {
    for (const nativeAppearance of ["dark", "unknown"]) {
        assert.equal(
            documentEligibility(active, { ...authority, nativeAppearance }, 1),
            "native-dark",
        );
        assert.equal(
            documentEligibility({ ...active, useMyTheme: true }, { ...authority, nativeAppearance }, 1),
            "active",
        );
        assert.equal(
            documentEligibility({ ...active, active: false, preview: true }, { ...authority, nativeAppearance }, 1),
            "preview",
        );
    }
    assert.equal(
        documentEligibility(active, { ...authority, nativeAppearance: "light" }, 1),
        "active",
    );
    assert.equal(
        documentEligibility({ ...active, preview: true }, { ...authority, paused: true, nativeAppearance: "dark" }, 1),
        "paused",
    );
});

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
        assert.equal(observeAccess(access, grant(4)), true);
        assert.equal(observeAccess(access, { version: 1, revision: 6, ...malformed }), false);
        assert.equal(observeAccess(access, grant(5)), false);
        access.bridgeFailed();
        assert.equal(
            documentEligibility(active, { ...authority, access: access.result }, 1),
            "access-unknown",
        );
        assert.equal(observeAccess(access, grant(6)), false);
        assert.equal(observeAccess(access, grant(7)), true);
    }
});

test("bridge failure bounds finite evidence and rejects a stale same-revision replay", () => {
    const cache = new NativeAccess();
    assert.equal(observeAccess(cache, {
        version: 1,
        revision: 1,
        status: "valid",
        evidence: { validUntil: 1000 },
    }), true);
    assert.deepEqual(cache.result, {
        status: "valid",
        evidence: { validity: { kind: "finite", validUntil: 1000 } },
    });
    assert.equal(documentEligibility(active, { ...authority, access: cache.result }, 999), "active");
    assert.equal(documentEligibility(active, { ...authority, access: cache.result }, 1000), "access-unknown");

    assert.equal(observeAccess(cache, {
        version: 2,
        revision: 2,
        status: "valid",
        evidence: { validity: { kind: "finite", validUntil: 2000 } },
    }), true);
    const acceptedRequestID = "00000000-0000-4000-8000-000000000101";
    assert.equal(observeAccess(cache, {
        version: 2,
        revision: 3,
        status: "valid",
        evidence: { validity: { kind: "nonExpiring" } },
    }, acceptedRequestID), true);
    assert.equal(
        documentEligibility(active, { ...authority, access: cache.result }, Number.MAX_VALUE),
        "active",
    );
    cache.bridgeFailed();
    assert.equal(
        documentEligibility(active, { ...authority, access: cache.result }, Number.MAX_VALUE),
        "access-unknown",
    );
    const replay = {
        version: 2,
        revision: 3,
        status: "valid",
        evidence: { validity: { kind: "nonExpiring" } },
    };
    assert.equal(cache.observe({ ...replay, requestID: acceptedRequestID }), false);
    assert.equal(observeAccess(cache, replay, "00000000-0000-4000-8000-000000000102"), false);
    assert.equal(documentEligibility(active, { ...authority, access: cache.result }, Number.MAX_VALUE), "access-unknown");
    assert.equal(observeAccess(cache, { ...replay, revision: 4 }, "00000000-0000-4000-8000-000000000103"), true);
    assert.equal(documentEligibility(active, { ...authority, access: cache.result }, Number.MAX_VALUE), "active");

    const finite = new NativeAccess();
    assert.equal(observeAccess(finite, {
        version: 2,
        revision: 1,
        status: "valid",
        evidence: { validity: { kind: "finite", validUntil: 2000 } },
    }), true);
    finite.bridgeFailed();
    assert.equal(documentEligibility(active, { ...authority, access: finite.result }, 1999), "active");
    assert.equal(documentEligibility(active, { ...authority, access: finite.result }, 2000), "access-unknown");

    const restarted = new NativeAccess();
    assert.equal(documentEligibility(active, { ...authority, access: restarted.result }, 1), "access-unknown");
});

test("bridge failure rejects an unseen delayed higher-revision reply", () => {
    const cache = new NativeAccess();
    assert.equal(cache.observe({
        version: 2,
        revision: 1,
        status: "valid",
        evidence: { validity: { kind: "nonExpiring" } },
    }), false);
    const delayedRequestID = "00000000-0000-4000-8000-000000000002";
    const freshRequestID = "00000000-0000-4000-8000-000000000003";
    const grant = (revision) => ({
        version: 2,
        revision,
        status: "valid",
        evidence: { validity: { kind: "nonExpiring" } },
    });

    assert.equal(observeAccess(cache, grant(1)), true);
    assert.equal(cache.beginRequest(delayedRequestID), true);
    cache.bridgeFailed();
    assert.equal(cache.beginRequest(freshRequestID), true);

    assert.equal(cache.observe({ ...grant(100), requestID: delayedRequestID }), false);
    assert.equal(cache.result.status, "bridge-failure");
    assert.equal(cache.observe({ ...grant(2), requestID: freshRequestID }), true);
});

test("refreshing is a wire status and bridge failure is synthesized locally", () => {
    const refreshing = new NativeAccess();
    assert.equal(observeAccess(refreshing, { version: 2, revision: 1, status: "refreshing" }), true);
    assert.equal(refreshing.result.status, "refreshing");

    const failedReply = new NativeAccess();
    assert.equal(observeAccess(failedReply, { version: 2, revision: 1, status: "bridge-failure" }), false);
    assert.equal(failedReply.result.status, "unknown");
    failedReply.bridgeFailed();
    assert.equal(failedReply.result.status, "bridge-failure");
});

test("unsupported revisions fence older and same-revision grants until a newer valid result", () => {
    const cache = new NativeAccess();
    const grant = (revision) => ({
        version: 1,
        revision,
        status: "valid",
        evidence: { validUntil: 1000 },
    });
    assert.equal(observeAccess(cache, grant(4)), true);
    assert.equal(observeAccess(cache, { version: 4, revision: 6, status: "valid" }), false);
    assert.equal(documentEligibility(active, { ...authority, access: cache.result }, 1), "access-unknown");
    cache.bridgeFailed();
    assert.equal(documentEligibility(active, { ...authority, access: cache.result }, 1), "access-unknown");
    assert.equal(observeAccess(cache, grant(5)), false);
    assert.equal(observeAccess(cache, grant(6)), false);
    assert.equal(observeAccess(cache, grant(7)), true);
    assert.equal(documentEligibility(active, { ...authority, access: cache.result }, 1), "active");
});

test("malformed version two evidence is rejected and poisons its revision", () => {
    const malformed = [
        undefined,
        null,
        {},
        { validity: null },
        { validity: { kind: "future" } },
        { validity: { kind: "finite" } },
        { validity: { kind: "finite", validUntil: Number.POSITIVE_INFINITY } },
        { validity: { kind: "nonExpiring", validUntil: 1000 } },
        { validity: { kind: "nonExpiring" }, validUntil: 1000 },
    ];
    for (const evidence of malformed) {
        const cache = new NativeAccess();
        const reply = {
            version: 2,
            revision: 2,
            status: "valid",
            ...(evidence === undefined ? {} : { evidence }),
        };
        assert.equal(observeAccess(cache, reply), false);
        assert.equal(documentEligibility(active, { ...authority, access: cache.result }, 1), "access-unknown");
        assert.equal(observeAccess(cache, {
            version: 2,
            revision: 2,
            status: "valid",
            evidence: { validity: { kind: "nonExpiring" } },
        }), false);
        assert.equal(observeAccess(cache, {
            version: 2,
            revision: 3,
            status: "valid",
            evidence: { validity: { kind: "nonExpiring" } },
        }), true);
    }
});

test("conflicting validity at one revision fails closed and cannot be repeated to restore access", () => {
    const cache = new NativeAccess();
    assert.equal(observeAccess(cache, {
        version: 2,
        revision: 8,
        status: "valid",
        evidence: { validity: { kind: "finite", validUntil: 1000 } },
    }), true);
    const permanent = {
        version: 2,
        revision: 8,
        status: "valid",
        evidence: { validity: { kind: "nonExpiring" } },
    };
    assert.equal(observeAccess(cache, permanent), false);
    assert.equal(documentEligibility(active, { ...authority, access: cache.result }, 1), "access-unknown");
    assert.equal(observeAccess(cache, permanent), false);
    assert.equal(observeAccess(cache, { ...permanent, revision: 9 }), true);
});

test("bridge failure releases non-expiring effects until a fresh grant, then invalidation cancels work", async () => {
    const cache = new NativeAccess();
    assert.equal(observeAccess(cache, {
        version: 2,
        revision: 1,
        status: "valid",
        evidence: { validity: { kind: "nonExpiring" } },
    }), true);
    const id = {
        profile: "normal",
        privateBrowsing: false,
        tab: 1,
        frame: 0,
        document: "top",
        connection: "access-lifecycle",
    };
    let activeEffect = false;
    let releases = 0;
    let deadlines = 0;
    const receiver = new DocumentReceiver(
        id,
        () => ({ ...authority, access: cache.result }),
        () => 100,
        () => {
            activeEffect = true;
            return () => {
                activeEffect = false;
                releases += 1;
            };
        },
        () => { deadlines += 1; },
    );
    const message = (revision) => ({
        recipient: id,
        revision,
        policy: active,
        topDocument: "top",
        topLevelURL: authority.topLevelURL,
        navigation: 0,
    });
    assert.equal(receiver.deliver(message(1)), true);
    assert.equal(activeEffect, true);
    assert.equal(deadlines, 0);

    cache.bridgeFailed();
    receiver.refresh();
    assert.equal(activeEffect, false);
    assert.equal(deadlines, 0);

    assert.equal(observeAccess(cache, {
        version: 2,
        revision: 2,
        status: "valid",
        evidence: { validity: { kind: "finite", validUntil: 200 } },
    }), true);
    assert.equal(receiver.deliver(message(2)), true);
    assert.equal(activeEffect, true);
    assert.equal(deadlines, 1);

    const pendingRead = startPendingResourceRead(receiver, "https://books.example/image.png");
    await pendingRead.started;
    assert.equal(observeAccess(cache, { version: 2, revision: 3, status: "inactive" }), true);
    receiver.refresh();
    assert.equal(activeEffect, false);
    assert.equal(releases, 2);
    assert.equal(pendingRead.signal.aborted, true);
    assert.equal(await pendingRead.result, undefined);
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
        (_effect, appearance) => {
            state.active = true;
            state.applies += 1;
            if (appearance !== undefined && state === rendered) state.appearance = appearance;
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
        topLevelURL: "https://books.example/",
        topDocument: "top",
        navigation: 0,
        systemDark: true,
        instant: new Date("2026-01-01T12:00:00Z"),
        timeZone: "UTC",
        ...updates,
    }, read);
    return { rendered, address, connect, deliver };
};

test("committed frame delivery binds renderer appearance to the trusted top-level URL", () => {
    const { rendered, address, connect, deliver } = deliveryFixture();
    const parentURL = "https://parent.example/guide";
    const childURL = "https://child.example/article";
    const receiver = connect("inherited-appearance", () => ({ ...authority, topLevelURL: parentURL }));
    const snapshot = {
        revision: 3,
        records: [
            { scope: { kind: "host", host: "parent.example" }, fields: { background: "#111111" } },
            { scope: { kind: "host", host: "child.example" }, fields: { background: "#eeeeee" } },
        ],
    };

    assert.equal(deliver(receiver, address("inherited-appearance"), { status: "committed", snapshot }, {
        topLevelURL: parentURL,
        url: childURL,
    }), true);
    assert.equal(rendered.appearance?.background, "#111111");
    receiver.disconnect();
});

test("committed delivery advances through resolver candidates before applying an appearance", () => {
    const recipient = {
        profile: "normal",
        privateBrowsing: false,
        tab: 4,
        frame: 0,
        document: "top",
        connection: "render-fallback",
    };
    let applied;
    const receiver = new DocumentReceiver(
        recipient,
        () => authority,
        () => 1,
        (_effect, appearance) => {
            applied = appearance;
            return () => {};
        },
        () => {},
    );
    const custom = {kind: "theme", themeID: "night"};
    const snapshot = {
        revision: 3,
        records: [
            {scope: {kind: "global"}, fields: {theme: "night"}},
            {scope: custom, fields: {brightness: 201, warmth: 30}},
            {scope: {kind: "host", host: "books.example"}, fields: {
                brightness: 250,
                contrast: -1,
                saturation: 250,
                warmth: 101,
                imageDimming: -1,
                background: "rgb(8 12 16 / nope)",
            }},
        ],
    };
    const delivered = deliverCommittedPreferences(receiver, {
        recipient,
        generation: 0,
        url: "https://books.example/",
        topLevelURL: "https://books.example/",
        topDocument: "top",
        navigation: 0,
        systemDark: true,
        instant: new Date("2026-01-01T12:00:00Z"),
        timeZone: "UTC",
    }, {status: "committed", snapshot});

    assert.equal(delivered, true);
    assert.equal(applied?.brightness, 100);
    assert.equal(applied?.contrast, 100);
    assert.equal(applied?.saturation, 100);
    assert.equal(applied?.warmth, 30);
    assert.equal(applied?.imageDimming, 0);
    assert.equal(applied?.background, "#202124");
    receiver.disconnect();
});

test("committed delivery skips contextual and comment-decorated colors before choosing theme values", () => {
    const originalCSS = Object.getOwnPropertyDescriptor(globalThis, "CSS");
    Object.defineProperty(globalThis, "CSS", {
        configurable: true,
        value: {supports: (property) => property === "color"},
    });
    try {
        const recipient = {
            profile: "normal",
            privateBrowsing: false,
            tab: 5,
            frame: 0,
            document: "context-color-fallback",
            connection: "render-fallback",
        };
        let applied;
        const receiver = new DocumentReceiver(
            recipient,
            () => authority,
            () => 1,
            (_effect, appearance) => {
                applied = appearance;
                return () => {};
            },
            () => {},
        );
        const snapshot = {
            revision: 4,
            records: [
                {scope: {kind: "global"}, fields: {theme: "night"}},
                {scope: {kind: "host", host: "books.example"}, fields: {
                    background: "#abcdef",
                    text: "#fedcba",
                    brightness: 80,
                }},
                {scope: {kind: "page", host: "books.example", path: "/"}, fields: {
                    background: "currentColor",
                    text: "var(--page-text)",
                    link: "papayawhip/**/",
                    brightness: 250,
                }},
                {scope: {kind: "theme", themeID: "night"}, fields: {
                    background: "papayawhip",
                    text: "rgb(8 9 10)",
                    link: "purple",
                    brightness: 112,
                }},
            ],
        };
        const delivered = deliverCommittedPreferences(receiver, {
            recipient,
            generation: 0,
            url: "https://books.example/",
            topLevelURL: "https://books.example/",
            topDocument: "top",
            navigation: 0,
            systemDark: true,
            instant: new Date("2026-01-01T12:00:00Z"),
            timeZone: "UTC",
        }, {status: "committed", snapshot});

        assert.equal(delivered, true);
        assert.equal(applied?.background, "papayawhip");
        assert.equal(applied?.text, "rgb(8 9 10)");
        assert.equal(applied?.link, "purple");
        assert.equal(applied?.brightness, 112);
        receiver.disconnect();
    } finally {
        if (originalCSS) Object.defineProperty(globalThis, "CSS", originalCSS);
        else delete globalThis.CSS;
    }
});

test("a delivery for a different top-level URL cannot bind to the current document", () => {
    const { rendered, address, connect, deliver } = deliveryFixture();
    const parentURL = "https://parent.example/";
    const receiver = connect("wrong-top-level-url", () => ({ ...authority, topLevelURL: parentURL }));
    const snapshot = { revision: 1, records: [{ scope: { kind: "device" }, fields: { activation: "on" } }] };

    assert.equal(deliver(receiver, address("wrong-top-level-url"), { status: "committed", snapshot }, {
        topLevelURL: "https://other.example/",
        url: parentURL,
    }), false);
    assert.equal(rendered.active, false);
    receiver.disconnect();
});

test("siblings inherit top-level settings while permission and native appearance remain frame-scoped", () => {
    const topLevelURL = "https://parent.example/guide";
    const snapshot = {
        revision: 4,
        records: [
            {scope: {kind: "host", host: "parent.example"}, fields: {background: "#111111"}},
            {scope: {kind: "host", host: "light.example"}, fields: {background: "#eeeeee"}},
            {scope: {kind: "host", host: "dark.example"}, fields: {background: "#dddddd"}},
        ],
    };
    const makeFrame = ({frame, document, url, grant, nativeAppearance}) => {
        const recipient = {
            profile: "normal",
            privateBrowsing: false,
            tab: 4,
            frame,
            document,
            connection: `frame-${frame}`,
        };
        const state = {appearance: undefined, applies: 0};
        const localAuthority = {...authority, grant, nativeAppearance, topLevelURL};
        const receiver = new DocumentReceiver(
            recipient,
            () => localAuthority,
            () => 1,
            (_effect, appearance) => {
                state.applies += 1;
                state.appearance = appearance;
                return () => { state.applies -= 1; };
            },
            () => {},
        );
        const delivered = deliverCommittedPreferences(receiver, {
            recipient,
            generation: 0,
            url,
            topLevelURL,
            topDocument: "top",
            navigation: 0,
            systemDark: true,
            instant: new Date("2026-01-01T12:00:00Z"),
            timeZone: "UTC",
        }, {status: "committed", snapshot});
        return {authority: localAuthority, delivered, receiver, state};
    };
    const parent = makeFrame({
        frame: 0,
        document: "top",
        url: topLevelURL,
        grant: "granted",
        nativeAppearance: "light",
    });
    const deniedChild = makeFrame({
        frame: 1,
        document: "denied-child",
        url: "https://denied.example/article",
        grant: "denied",
        nativeAppearance: "light",
    });
    const lightSibling = makeFrame({
        frame: 2,
        document: "light-sibling",
        url: "https://light.example/article",
        grant: "granted",
        nativeAppearance: "light",
    });
    const darkSibling = makeFrame({
        frame: 3,
        document: "dark-sibling",
        url: "https://dark.example/article",
        grant: "granted",
        nativeAppearance: "dark",
    });

    assert.equal(parent.delivered, true);
    assert.equal(deniedChild.delivered, false);
    assert.equal(deniedChild.state.applies, 0);
    assert.equal(lightSibling.delivered, true);
    assert.equal(darkSibling.delivered, true);
    assert.equal(lightSibling.state.appearance.background, "#111111");
    assert.equal(darkSibling.state.applies, 0);
    assert.equal(documentEligibility(active, lightSibling.authority, 1), "active");
    assert.equal(documentEligibility({...active, useMyTheme: false}, darkSibling.authority, 1), "native-dark");

    for (const frame of [parent, deniedChild, lightSibling, darkSibling]) frame.receiver.disconnect();
});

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

        const pending = startPendingResourceRead(receiver, "https://books.example/image.png");
        await pending.started;
        const malformed = {
            revision: 2,
            records: [
                { scope: { kind: "device" }, fields: { activation: "off" } },
                { scope: { kind: "host", host: "books.example" }, fields: { background: "\uFEFF" } },
            ],
        };
        assert.equal(deliver(receiver, address("malformed-snapshot"), { status: "committed", snapshot: malformed }, {
            generation: 1,
        }), false);
        assert.equal(rendered.active, false);
        assert.equal(rendered.releases, 1);
        assert.equal(pending.signal.aborted, true);
        assert.equal(await pending.result, undefined);
    });

    await t.test("receiver identity and generation gate read failures before they affect current work", async () => {
        const { address, connect, deliver } = deliveryFixture();
        const state = { active: false, applies: 0, releases: 0 };
        let authorityReads = 0;
        const receiver = connect("current-connection", () => {
            authorityReads += 1;
            return authority;
        }, () => 1, state);
        const valid = {
            revision: 1,
            records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
        };
        assert.equal(deliver(receiver, address("current-connection"), {
            status: "committed",
            snapshot: valid,
        }, { generation: 4 }), true);
        assert.deepEqual(state, { active: true, applies: 1, releases: 0 });

        const pending = startPendingResourceRead(receiver, "https://books.example/image.png");
        await pending.started;
        const callsBeforeStaleResults = authorityReads;
        const rejected = [
            [{ ...address("current-connection"), tab: 9 }, { status: "unavailable" }, { generation: 5 }],
            [address("old-connection"), { status: "future" }, { generation: 5 }],
            [address("current-connection"), { status: "unavailable" }, { generation: 4 }],
            [address("current-connection"), { status: "future" }, { generation: 4 }],
            [address("current-connection"), { status: "unavailable" }, { generation: 5, topDocument: "old-top" }],
        ];
        for (const [recipient, read, updates] of rejected) {
            assert.equal(deliver(receiver, recipient, read, updates), false);
            assert.deepEqual(state, { active: true, applies: 1, releases: 0 });
            assert.equal(pending.signal.aborted, false);
        }
        assert.equal(authorityReads, callsBeforeStaleResults + 1);
        assert.equal(await receiver.readResource(
            "https://books.example/current.png",
            () => true,
            async () => ({ value: "still-eligible" }),
        ), "still-eligible");

        assert.equal(deliver(receiver, address("current-connection"), { status: "unavailable" }, {
            generation: 5,
        }), false);
        assert.deepEqual(state, { active: false, applies: 1, releases: 1 });
        assert.equal(pending.signal.aborted, true);
        assert.equal(await pending.result, undefined);

        assert.equal(deliver(receiver, address("current-connection"), {
            status: "committed",
            snapshot: valid,
        }, { generation: 4 }), false);
        assert.deepEqual(state, { active: false, applies: 1, releases: 1 });

        const replacement = connect("fresh-connection", () => authority, () => 1, state);
        assert.equal(deliver(replacement, address("fresh-connection"), {
            status: "committed",
            snapshot: valid,
        }), true);
        assert.deepEqual(state, { active: true, applies: 2, releases: 1 });
        replacement.disconnect();
        assert.deepEqual(state, { active: false, applies: 2, releases: 2 });
    });

    await t.test("independent permission, access, pause, and document changes still retire work", async () => {
        for (const [name, change] of [
            ["permission", { grant: "denied" }],
            ["inactive-access", { access: { status: "inactive" } }],
            ["unknown-access", { access: { status: "unknown" } }],
            ["pause", { paused: true }],
            ["document", { topDocument: "next", navigation: 1 }],
        ]) {
            const { address, connect, deliver } = deliveryFixture();
            const state = { active: false, applies: 0, releases: 0 };
            let current = authority;
            const receiver = connect(`authority-${name}`, () => current, () => 1, state);
            const valid = {
                revision: 1,
                records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
            };
            assert.equal(deliver(receiver, address(`authority-${name}`), {
                status: "committed",
                snapshot: valid,
            }), true);
            const pending = startPendingResourceRead(receiver, "https://books.example/pending.png");
            await pending.started;
            current = { ...authority, ...change };
            receiver.refresh();
            assert.deepEqual(state, { active: false, applies: 1, releases: 1 });
            assert.equal(pending.signal.aborted, true);
            assert.equal(await pending.result, undefined);
            receiver.disconnect();
        }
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

        const pending = startPendingResourceRead(receiver, "https://books.example/image.png");
        await pending.started;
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
        }, { generation: 1 }), false);
        assert.equal(rendered.active, false);
        assert.equal(rendered.applies, 1);
        assert.equal(rendered.releases, 1);
        assert.equal(pending.signal.aborted, true);
        assert.equal(await pending.result, undefined);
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
        assert.equal(deliver(receiver, address("unavailable-read"), { status: "unavailable" }, { generation: 1 }), false);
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
        const pending = startPendingResourceRead(receiver, "https://books.example/image.png");
        await pending.started;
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
        assert.equal(pending.signal.aborted, true);
        assert.equal(await pending.result, undefined);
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
        receiver.refresh();
        assert.equal(rendered.active, false);
        assert.equal(rendered.releases, 1);
    });

    await t.test("expired access removes the existing effect", () => {
        const { rendered, address, connect, deliver } = deliveryFixture();
        let now = 1;
        const expiringAuthority = {
            ...authority,
            access: { status: "valid", evidence: { validity: { kind: "finite", validUntil: 10 } } },
        };
        const valid = {
            revision: 1,
            records: [{ scope: { kind: "device" }, fields: { activation: "on" } }],
        };
        const receiver = connect("expiring", () => expiringAuthority, () => now);
        assert.equal(deliver(receiver, address("expiring"), { status: "committed", snapshot: valid }), true);
        now = 10;
        receiver.refresh();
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
        assert.equal(deliver(receiver, address("unknown-status"), { status: "future" }, { generation: 1 }), false);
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
        topLevelURL: "https://books.example/",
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
    assert.deepEqual(missingContextState, { active: true, applies: 1, releases: 0 });
    assert.equal(deliverCommittedPreferences(
        missingContext,
        context(missingContextAddress, 1, { timeZone: "" }),
        read(valid),
    ), false);
    assert.deepEqual(missingContextState, { active: false, applies: 1, releases: 1 });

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
        assert.deepEqual(state, { active: true, applies: 1, releases: 0 });
        receiver.disconnect();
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
    const pending = startPendingResourceRead(throwing, "https://books.example/image.png");
    await pending.started;
    throwFromAuthority = true;
    authorityCalls = 0;
    const next = { revision: 2, records: [{ scope: { kind: "device" }, fields: { activation: "on" } }] };
    assert.equal(deliverCommittedPreferences(throwing, context(throwingAddress, 1), read(next)), false);
    assert.equal(throwingState.active, false);
    assert.equal(pending.signal.aborted, true);
    assert.equal(await pending.result, undefined);
});
