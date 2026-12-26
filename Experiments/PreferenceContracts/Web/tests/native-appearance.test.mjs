import assert from "node:assert/strict";
import test from "node:test";

const appearanceModule = await import("../src/native-appearance-monitor.ts").catch(() => undefined);
const classifyNativeAppearance = appearanceModule?.classifyNativeAppearance;
const NativeAppearanceMonitor = appearanceModule?.NativeAppearanceMonitor;

function pageAppearance({
    rootScheme = "normal",
    bodyScheme = "normal",
    rootBackground = "rgba(0, 0, 0, 0)",
    bodyBackground = "rgba(0, 0, 0, 0)",
    heroBackground = "rgb(0, 0, 0)",
    metaSchemes = [],
} = {}) {
    const root = {};
    const body = {};
    const hero = {};
    const document = {
        documentElement: root,
        body,
        contains: (element) => element === root || element === body || element === hero,
    };
    root.parentNode = document;
    body.parentNode = root;
    hero.parentNode = body;
    body.children = [hero];
    const computed = new Map([
        [root, { colorScheme: rootScheme, backgroundColor: rootBackground }],
        [body, { colorScheme: bodyScheme, backgroundColor: bodyBackground }],
        [hero, { colorScheme: "normal", backgroundColor: heroBackground }],
    ]);
    document.hero = hero;
    document.defaultView = { getComputedStyle: (element) => computed.get(element) };
    document.querySelectorAll = () => metaSchemes.map((content) => ({ getAttribute: () => content }));
    return document;
}

test("native appearance uses declared schemes and the page canvas, not dark page sections", () => {
    assert.equal(typeof classifyNativeAppearance, "function", "the page appearance classifier is exported");
    if (!classifyNativeAppearance) return;

    assert.equal(
        classifyNativeAppearance(pageAppearance({ rootScheme: "light", rootBackground: "rgb(250, 250, 250)" })),
        "light",
    );
    assert.equal(
        classifyNativeAppearance(pageAppearance({ rootBackground: "rgb(18, 20, 22)" })),
        "dark",
    );
    const pageWithDarkHero = pageAppearance({ rootBackground: "rgb(250, 250, 250)" });
    assert.equal(pageWithDarkHero.contains(pageWithDarkHero.hero), true);
    assert.equal(classifyNativeAppearance(pageWithDarkHero), "light");
    assert.equal(
        classifyNativeAppearance(pageAppearance({
            rootBackground: "rgb(250, 250, 250)",
            bodyBackground: "rgb(0, 0, 0)",
        })),
        "light",
    );
    assert.equal(
        classifyNativeAppearance(pageAppearance({ bodyBackground: "rgb(18, 20, 22)" })),
        "dark",
    );
    assert.equal(
        classifyNativeAppearance(pageAppearance({ metaSchemes: ["dark"] })),
        "dark",
    );
    assert.equal(
        classifyNativeAppearance(pageAppearance({ rootScheme: "dark", rootBackground: "rgb(255, 255, 255)" })),
        "unknown",
    );
    assert.equal(
        classifyNativeAppearance(pageAppearance({ rootBackground: "rgba(250, 250, 250, 1)" })),
        "light",
    );
    assert.equal(
        classifyNativeAppearance(pageAppearance({
            rootBackground: "rgb(250, 250, 250)",
            bodyBackground: "rgba(0, 0, 0, 0.5)",
        })),
        "light",
    );
    assert.equal(
        classifyNativeAppearance(pageAppearance({
            rootBackground: "rgba(0, 0, 0, 0)",
            bodyBackground: "rgba(0, 0, 0, 0.5)",
        })),
        "unknown",
    );
    assert.equal(classifyNativeAppearance(pageAppearance()), "unknown");
});

test("appearance monitoring coalesces page notices and retires pending refreshes", async () => {
    assert.equal(typeof NativeAppearanceMonitor, "function", "the bounded appearance monitor is exported");
    if (!NativeAppearanceMonitor) return;

    const root = {};
    const body = {};
    const ownedNode = {};
    let outputEnabled = true;
    let suspensionCount = 0;
    let disconnectCount = 0;
    const eventListeners = new Map();
    const mediaListeners = new Set();
    let mutationCallback;
    let observedOptions;
    class MutationObserver {
        constructor(callback) {
            mutationCallback = callback;
        }
        observe(_root, options) { observedOptions = options; }
        disconnect() {
            disconnectCount += 1;
        }
    }
    const media = {
        addEventListener: (_name, listener) => mediaListeners.add(listener),
        removeEventListener: (_name, listener) => mediaListeners.delete(listener),
    };
    const document = {
        documentElement: root,
        body,
        defaultView: {
            MutationObserver,
            getComputedStyle: (element) => ({
                colorScheme: "normal",
                backgroundColor: element === root
                    ? outputEnabled ? "rgb(12, 12, 12)" : "rgb(250, 250, 250)"
                    : "rgba(0, 0, 0, 0)",
            }),
            matchMedia: () => media,
        },
        querySelectorAll: () => [],
        addEventListener: (name, listener) => {
            const listeners = eventListeners.get(name) ?? new Set();
            listeners.add(listener);
            eventListeners.set(name, listeners);
        },
        removeEventListener: (name, listener) => eventListeners.get(name)?.delete(listener),
    };
    const monitor = new NativeAppearanceMonitor(document, {
        outputOwnership: {
            isOwnedNode: (node) => node === ownedNode,
            ownsAttribute: () => false,
        },
        withOutputSuspended: (readWebsite) => {
            suspensionCount += 1;
            outputEnabled = false;
            try {
                return readWebsite();
            } finally {
                outputEnabled = true;
            }
        },
    });

    assert.equal(monitor.current(), "light");
    assert.equal(outputEnabled, true);
    assert.equal(suspensionCount, 1);

    const controller = new AbortController();
    let notifications = 0;
    const stop = monitor.observe(() => notifications++, controller.signal);
    assert.ok(observedOptions.attributeFilter.includes("data-theme"));
    const dispatch = (name, event = {}) => {
        for (const listener of eventListeners.get(name) ?? []) listener(event);
    };
    dispatch("website-renderer-stylesheet-replaced", { detail: { access: "valid", appearance: "light" } });
    dispatch("website-renderer-stylesheet-replaced", { detail: { access: "invalid", appearance: "dark" } });
    dispatch("website-renderer-inline-style-change", { detail: { property: "all", value: "forged" } });
    dispatch("load", { target: { nodeType: 1, localName: "img", relList: { contains: () => false } } });
    dispatch("load", { target: { nodeType: 1, localName: "link", relList: { contains: (name) => name === "stylesheet" } } });
    mutationCallback([{ type: "childList", addedNodes: [ownedNode], removedNodes: [] }]);
    mutationCallback([{ type: "attributes", target: root, attributeName: "style" }]);
    mutationCallback([{ type: "attributes", target: root, attributeName: "data-theme" }]);
    for (const listener of mediaListeners) listener({ matches: true });
    await Promise.resolve();
    assert.equal(notifications, 1);

    dispatch("website-renderer-stylesheet-replaced");

    controller.abort();
    stop();
    await Promise.resolve();
    assert.equal(disconnectCount, 1);
    dispatch("website-renderer-stylesheet-replaced");
    await Promise.resolve();
    assert.equal(notifications, 1);
});

test("page CSSOM notices ignore renderer-owned sheets and refresh website sheets", async () => {
    const document = pageAppearance({
        rootScheme: "light",
        rootBackground: "rgb(250, 250, 250)",
    });
    const websiteSheet = {};
    const rendererSheet = {};
    const visibleSheets = [websiteSheet, rendererSheet];
    document.adoptedStyleSheets = visibleSheets;
    document.styleSheets = [];
    document.documentElement.querySelectorAll = () => [];
    const eventListeners = new Map();
    document.addEventListener = (name, listener) => {
        const listeners = eventListeners.get(name) ?? new Set();
        listeners.add(listener);
        eventListeners.set(name, listeners);
    };
    document.removeEventListener = (name, listener) => eventListeners.get(name)?.delete(listener);

    const monitor = new NativeAppearanceMonitor(document, {
        outputOwnership: { isOwnedNode: () => false },
        withOutputSuspended: (readWebsite) => {
            document.adoptedStyleSheets = [websiteSheet];
            try {
                return readWebsite();
            } finally {
                document.adoptedStyleSheets = visibleSheets;
            }
        },
    });
    assert.equal(monitor.current(), "light");

    const controller = new AbortController();
    const changes = [];
    const stop = monitor.observe((change) => changes.push(change), controller.signal);
    const dispatch = (adoptedIndex) => {
        for (const listener of eventListeners.get("website-renderer-cssom-change") ?? []) {
            listener({
                type: "website-renderer-cssom-change",
                detail: { address: { root: "document", adoptedIndex } },
            });
        }
    };

    dispatch(1);
    await Promise.resolve();
    assert.deepEqual(changes, []);

    dispatch(0);
    await Promise.resolve();
    assert.deepEqual(changes, [{ kind: "stylesheets", sheets: [websiteSheet] }]);

    controller.abort();
    stop();
});

test("a primitive open-shadow notice starts observation on the live root", () => {
    assert.equal(typeof NativeAppearanceMonitor, "function", "the appearance monitor is exported");
    if (!NativeAppearanceMonitor) return;

    const observedRoots = [];
    const listeners = new Map();
    const document = { nodeType: 9, childNodes: [], styleSheets: [], adoptedStyleSheets: [] };
    const host = { nodeType: 1, ownerDocument: document, childNodes: [], shadowRoot: null };
    const html = {
        nodeType: 1,
        childNodes: [host],
        querySelectorAll: () => [host],
    };
    document.childNodes.push(html);
    document.documentElement = html;
    document.body = { nodeType: 1, parentNode: html };
    html.parentNode = document;
    host.parentNode = html;
    document.querySelectorAll = () => [host];
    document.addEventListener = (name, listener) => {
        const values = listeners.get(name) ?? new Set();
        values.add(listener);
        listeners.set(name, values);
    };
    document.removeEventListener = (name, listener) => listeners.get(name)?.delete(listener);
    class MutationObserver {
        observe(root) {
            observedRoots.push(root);
        }
        disconnect() {}
    }
    document.defaultView = {
        MutationObserver,
        getComputedStyle: () => ({ colorScheme: "normal", backgroundColor: "rgb(255, 255, 255)" }),
    };
    const monitor = new NativeAppearanceMonitor(document, {
        outputOwnership: { isOwnedNode: () => false },
        withOutputSuspended: (readWebsite) => readWebsite(),
    });
    const controller = new AbortController();
    const stop = monitor.observe(() => {}, controller.signal);
    const shadow = {
        mode: "open",
        host,
        ownerDocument: document,
        childNodes: [],
        querySelectorAll: () => [],
        adoptedStyleSheets: [],
    };
    host.shadowRoot = shadow;
    for (const listener of listeners.get("website-renderer-open-shadow-root") ?? []) {
        listener({ detail: { address: { root: "shadow", hostPath: [0, 0] } } });
    }

    assert.ok(observedRoots.includes(shadow));
    controller.abort();
    stop();
});
