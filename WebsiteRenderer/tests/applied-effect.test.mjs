import assert from "node:assert/strict";
import test from "node:test";
import {JSDOM} from "jsdom";
import {loadRuntime} from "./runtime-helpers.mjs";

function nextMutationTurn(window) {
    return new Promise((resolve) => window.setTimeout(resolve, 0));
}

function useManualObserver(window) {
    const observers = [];
    window.MutationObserver = class {
        constructor(callback) {
            this.callback = callback;
            this.disconnected = false;
            observers.push(this);
        }

        observe(target, options) {
            this.target = target;
            this.options = options;
        }

        takeRecords() {
            return [];
        }

        disconnect() {
            this.disconnected = true;
        }

        deliver(records) {
            this.callback(records);
        }
    };
    return () => observers.at(-1);
}

test("renderer output is suppressed while website mutations resume observation", async (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let observed = 0;
    let outputStyle;
    const renderer = {
        enable() {
            outputStyle = window.document.createElement("style");
            outputStyle.className = "darkreader";
            window.document.head.append(outputStyle);
        },
        disable() {
            window.document.querySelectorAll("style.darkreader").forEach((style) => style.remove());
        },
        outputOwnership: {isOwnedNode: (node) => node === outputStyle},
    };

    const effect = createAppliedEffect({
        document: window.document,
        renderer,
        isCurrent: () => true,
        onMutation: () => observed++,
    });
    await nextMutationTurn(window);
    assert.equal(observed, 0);

    window.document.body.append(window.document.createElement("article"));
    await nextMutationTurn(window);
    assert.equal(observed, 1);

    effect.dispose();
    effect.dispose();
    await nextMutationTurn(window);
    assert.equal(observed, 1);
});

test("refresh delegates selected sheets to the maintained incremental interface", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const sheet = {};
    const refreshed = [];
    let enables = 0;
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {
            enable() { enables++; },
            disable() {},
            refreshStylesheets(sheets) { refreshed.push(...sheets); },
        },
        isCurrent: () => true,
    });

    assert.equal(effect.refresh([sheet]), true);
    assert.equal(enables, 1);
    assert.deepEqual(refreshed, [sheet]);
    effect.dispose();
});

test("the receiver-scoped resource loader owns Dark Reader hooks for the effect lifetime", async (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const previousFetch = async () => "previous";
    const previousAuthorize = async () => true;
    const plugins = {fetch: previousFetch, authorize: previousAuthorize, retained: "other-plugin"};
    const events = [];
    let ownedFetch;
    const resourceLoader = {
        async authorize(request) {
            events.push(["authorize", request.url]);
            return true;
        },
        async fetch(request) {
            events.push(["fetch", request.url]);
            return "data:text/css,authorized";
        },
        invalidate(origin) { events.push(["invalidate", origin]); },
        dispose() { events.push(["loader-dispose"]); },
    };
    const renderer = {
        Plugins: plugins,
        enable() { ownedFetch = plugins.fetch; events.push(["enable"]); },
        disable() { events.push(["disable"]); },
    };
    const effect = createAppliedEffect({
        document: window.document,
        renderer,
        resourceLoader,
        isCurrent: () => true,
    });
    const request = {url: "https://cdn.example/theme.css", responseType: "text", origin: "https://site.example"};

    assert.notEqual(ownedFetch, previousFetch);
    assert.equal(await plugins.authorize(request), true);
    assert.equal(await ownedFetch(request), "data:text/css,authorized");
    effect.dispose();
    assert.equal(plugins.fetch, previousFetch);
    assert.equal(plugins.authorize, previousAuthorize);
    assert.equal(plugins.retained, "other-plugin");
    assert.deepEqual(events.map(([kind]) => kind), ["enable", "authorize", "fetch", "disable", "loader-dispose"]);
});

test("restores inherited Dark Reader hooks without creating own properties", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const previousFetch = async () => "previous";
    const previousAuthorize = async () => true;
    const plugins = Object.create({fetch: previousFetch, authorize: previousAuthorize});
    const renderer = {Plugins: plugins, enable() {}, disable() {}};
    const effect = createAppliedEffect({
        document: window.document,
        renderer,
        resourceLoader: {
            authorize: async () => true,
            fetch: async () => "data:text/css,authorized",
            invalidate() {},
            dispose() {},
        },
        isCurrent: () => true,
    });

    assert.equal(Object.hasOwn(plugins, "fetch"), true);
    assert.equal(Object.hasOwn(plugins, "authorize"), true);
    effect.dispose();
    assert.equal(Object.hasOwn(plugins, "fetch"), false);
    assert.equal(Object.hasOwn(plugins, "authorize"), false);
    assert.equal(plugins.fetch, previousFetch);
    assert.equal(plugins.authorize, previousAuthorize);
});

test("rolls back the first resource hook when the second hook cannot be installed", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const previousFetch = async () => "previous";
    const previousAuthorize = async () => true;
    const plugins = {fetch: previousFetch};
    Object.defineProperty(plugins, "authorize", {
        configurable: false,
        enumerable: true,
        writable: false,
        value: previousAuthorize,
    });
    let enables = 0;
    const renderer = {
        Plugins: plugins,
        enable() { enables++; },
        disable() {},
    };

    assert.throws(() => createAppliedEffect({
        document: window.document,
        renderer,
        resourceLoader: {
            authorize: async () => true,
            fetch: async () => "data:text/css,authorized",
            invalidate() {},
            dispose() {},
        },
        isCurrent: () => true,
    }));
    assert.equal(enables, 0);
    assert.equal(plugins.fetch, previousFetch);
    assert.equal(plugins.authorize, previousAuthorize);
});

test("resource invalidation removes renderer output before invalidating origin data", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const events = [];
    let output;
    const renderer = {
        Plugins: {},
        enable() {
            output = window.document.createElement("style");
            output.className = "renderer-output";
            window.document.head.append(output);
            events.push("enable");
        },
        disable() {
            window.document.querySelectorAll("style.renderer-output").forEach((node) => node.remove());
            output = undefined;
            events.push("disable");
        },
    };
    const effect = createAppliedEffect({
        document: window.document,
        renderer,
        resourceLoader: {
            authorize: async () => true,
            fetch: async () => "data:image/png;base64,AA==",
            invalidate(origin) {
                assert.equal(window.document.querySelector("style.renderer-output"), null);
                events.push(`invalidate:${origin}`);
            },
            dispose() {},
        },
        isCurrent: () => true,
    });

    assert.equal(effect.invalidateResource("https://cdn.example/image.png"), true);
    assert.deepEqual(events, ["enable", "disable", "invalidate:https://cdn.example", "enable"]);
    assert.ok(window.document.querySelector("style.renderer-output"));
    effect.dispose();
});

test("a resource result from a disposed effect cannot reach the renderer", async (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const deferred = Promise.withResolvers();
    let hook;
    let current = true;
    const renderer = {
        Plugins: {},
        enable() { hook = renderer.Plugins.fetch; },
        disable() {},
    };
    const effect = createAppliedEffect({
        document: window.document,
        renderer,
        resourceLoader: {
            authorize: async () => true,
            fetch: () => deferred.promise,
            invalidate() {},
            dispose() {},
        },
        isCurrent: () => current,
    });
    const result = hook({url: "https://cdn.example/image.png", responseType: "data-url"});
    current = false;
    effect.dispose();
    deferred.resolve("data:image/png;base64,AA==");

    assert.equal(await result, undefined);
});

test("output suspension exposes website appearance and restores transformed output", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const operations = [];
    let rendered = false;
    const renderer = {
        enable() { rendered = true; operations.push("enable"); },
        disable() { rendered = false; operations.push("disable"); },
        refreshStylesheets() {},
    };
    const effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});

    const websiteAppearance = effect.withOutputSuspended(() => {
        assert.equal(rendered, false);
        operations.push("read");
        return "website-authored";
    });

    assert.equal(websiteAppearance, "website-authored");
    assert.equal(rendered, true);
    assert.deepEqual(operations, ["enable", "disable", "read", "enable"]);
    effect.dispose();
});

test("output suspension resumes after a failed website read", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const failure = new Error("website read failed");
    let enabled = false;
    const renderer = {
        enable() { enabled = true; },
        disable() { enabled = false; },
        refreshStylesheets() {},
    };
    const effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});

    assert.throws(() => effect.withOutputSuspended(() => {
        assert.equal(enabled, false);
        throw failure;
    }), (error) => error === failure);
    assert.equal(enabled, true);
    effect.dispose();
});

test("output suspension preserves falsy renderer failures", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let failDisable = true;
    let reads = 0;
    let enabled = false;
    const renderer = {
        enable() { enabled = true; },
        disable() {
            enabled = false;
            if (failDisable) {
                failDisable = false;
                throw false;
            }
        },
        refreshStylesheets() {},
    };
    const effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});
    let didThrow = false;
    let thrown;

    try {
        effect.withOutputSuspended(() => {
            reads++;
        });
    } catch (error) {
        didThrow = true;
        thrown = error;
    }

    assert.equal(didThrow, true);
    assert.equal(thrown, false);
    assert.equal(reads, 0);
    assert.equal(enabled, true);
    effect.dispose();
});

test("output suspension rejects asynchronous reads and resumes the renderer", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let enabled = false;
    const renderer = {
        enable() { enabled = true; },
        disable() { enabled = false; },
        refreshStylesheets() {},
    };
    const effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});

    assert.throws(() => effect.withOutputSuspended(() => Promise.resolve("website appearance")), /synchronous/);
    assert.equal(enabled, true);
    effect.dispose();
});

test("output suspension requires a reader and stays inactive after disposal", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {enable() {}, disable() {}, refreshStylesheets() {}},
        isCurrent: () => true,
    });

    assert.throws(() => effect.withOutputSuspended(null), TypeError);
    effect.dispose();
    assert.equal(effect.withOutputSuspended(() => assert.fail("a disposed effect cannot read the website")), false);
});

test("reentrant disposal during output suspension never resumes retired output", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let effect;
    let enables = 0;
    let disables = 0;
    const renderer = {
        enable() { enables++; },
        disable() { disables++; },
        refreshStylesheets() {},
    };
    effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});
    const read = () => {
        effect.dispose();
        return "read";
    };

    effect.withOutputSuspended(read);

    assert.equal(enables, 1);
    assert.equal(disables, 2);
    assert.equal(effect.refresh(), false);
});

test("authority invalidation during output suspension disposes instead of resuming", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let current = true;
    let enables = 0;
    let disables = 0;
    const renderer = {
        enable() { enables++; },
        disable() { disables++; },
        refreshStylesheets() {},
    };
    const effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => current});

    effect.withOutputSuspended(() => { current = false; });

    assert.equal(enables, 1);
    assert.equal(disables, 2);
    assert.equal(effect.refresh(), false);
});

test("nested output suspension rejects a read after outer authority invalidation", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let current = true;
    let nestedReads = 0;
    let nestedResult;
    let enables = 0;
    let disables = 0;
    const renderer = {
        enable() { enables++; },
        disable() { disables++; },
        refreshStylesheets() {},
    };
    const effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => current});

    const outerResult = effect.withOutputSuspended(() => {
        current = false;
        nestedResult = effect.withOutputSuspended(() => {
            nestedReads++;
            return "stale website read";
        });
        return "outer read";
    });

    assert.equal(outerResult, "outer read");
    assert.equal(nestedResult, false);
    assert.equal(nestedReads, 0);
    assert.equal(enables, 1);
    assert.equal(disables, 2);
    assert.equal(effect.refresh(), false);
});

test("a failed refresh resumes observation and preserves the thrown error", async (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let calls = 0;
    let observed = 0;
    const failure = new Error("renderer refresh failed");
    let outputStyle;
    const renderer = {
        enable() {},
        refreshStylesheets() {
            calls++;
            outputStyle = window.document.createElement("style");
            outputStyle.className = "darkreader";
            window.document.head.append(outputStyle);
            throw failure;
        },
        disable() {},
        outputOwnership: {isOwnedNode: (node) => node === outputStyle},
    };
    const effect = createAppliedEffect({
        document: window.document,
        renderer,
        isCurrent: () => true,
        onMutation: () => observed++,
    });

    assert.throws(() => effect.refresh(), (error) => error === failure);
    assert.equal(calls, 1);
    await nextMutationTurn(window);
    window.document.body.append(window.document.createElement("article"));
    await nextMutationTurn(window);
    assert.equal(observed, 1);
    effect.dispose();
});

test("asynchronous renderer nodes and inline variables do not feed back as website mutations", async (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body><p id='target'></p></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let observed = 0;
    const target = window.document.getElementById("target");
    let outputStyle;
    const renderer = {
        enable() {
            window.setTimeout(() => {
                outputStyle = window.document.createElement("style");
                outputStyle.className = "darkreader";
                window.document.head.append(outputStyle);
                target.style.setProperty(
                    "--darkreader-inline-color",
                    "rgb(100, 110, 120)",
                );
            }, 0);
        },
        disable() {},
        outputOwnership: {
            isOwnedNode: (node) => node === outputStyle || node === outputStyle?.firstChild,
            ownsStyleProperty: (element, propertyName) =>
                element === target && propertyName === "--darkreader-inline-color",
        },
    };
    const effect = createAppliedEffect({
        document: window.document,
        renderer,
        isCurrent: () => true,
        onMutation: () => observed++,
    });

    await nextMutationTurn(window);
    await nextMutationTurn(window);
    assert.equal(observed, 0);
    window.document.body.append(window.document.createElement("article"));
    await nextMutationTurn(window);
    assert.equal(observed, 1);
    effect.dispose();
});

test("dispose retires observation and restores inline values even when renderer cleanup throws", async (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const failure = new Error("renderer cleanup failed");
    const restoreFailure = new Error("style restoration failed");
    const stopFailure = new Error("style lease disposal failed");
    const resourceAbort = new window.AbortController();
    let cancelResource;
    const pendingResource = new Promise((resolve) => {
        cancelResource = () => resolve("late resource");
        resourceAbort.signal.addEventListener("abort", cancelResource, {once: true});
    });
    const operations = [];
    const plugins = {};
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {
            Plugins: plugins,
            enable() {},
            disable() {
                operations.push("renderer");
                throw failure;
            },
        },
        resourceLoader: {
            authorize: async () => true,
            fetch() {
                operations.push("resource-fetch");
                return pendingResource;
            },
            invalidate() {},
            dispose() {
                operations.push("resource-dispose");
                resourceAbort.abort();
            },
        },
        isCurrent: () => true,
        inlineStyles: {
            restoreLatest() {
                operations.push("restore");
                throw restoreFailure;
            },
            dispose() {
                operations.push("stop");
                throw stopFailure;
            },
        },
    });
    const operation = plugins.fetch({
        url: "https://cdn.example/pending.css",
        responseType: "text",
        origin: "https://site.example",
    });

    assert.throws(() => effect.dispose(), (error) => error === failure);
    assert.equal(resourceAbort.signal.aborted, true);
    assert.equal(await operation, undefined);
    effect.dispose();
    assert.deepEqual(operations, ["resource-fetch", "renderer", "restore", "stop", "resource-dispose"]);
});

test("startup failure keeps its original error after attempting cleanup", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const startupFailure = new Error("renderer startup failed");
    let disabled = 0;

    assert.throws(() => createAppliedEffect({
        document: window.document,
        renderer: {
            enable() { throw startupFailure; },
            disable() { disabled++; throw new Error("cleanup failed"); },
        },
        isCurrent: () => true,
    }), (error) => error === startupFailure);
    assert.equal(disabled, 1);
});

test("mutation delivery trusts positive ownership and forwards website marker collisions", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body><p id='site'>site</p></body></html>", {
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());
    const getObserver = useManualObserver(window);
    const {createAppliedEffect} = loadRuntime(window);
    const observed = [];
    const target = window.document.getElementById("site");
    const variableTarget = window.document.createElement("p");
    const attributeOwner = window.document.createElement("p");
    const style = window.document.createElement("style");
    style.className = "darkreader";
    const ownedDescendant = window.document.createElement("span");
    style.append(ownedDescendant);
    const ownership = {
        isOwnedNode: (node) => node === style || node === ownedDescendant ||
            node?.parentNode === ownedDescendant || node?.parentNode === style,
        ownsAttribute: (node, name) => node === attributeOwner && name === "data-darkreader-mode",
        ownsStyleProperty: (node, name) => node === variableTarget && name === "--darkreader-inline-color",
    };
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {enable() {}, disable() {}, outputOwnership: ownership},
        isCurrent: () => true,
        onMutation: (records) => observed.push(...records),
    });
    const observer = getObserver();
    variableTarget.style.setProperty("--darkreader-inline-color", "blue");
    attributeOwner.setAttribute("data-darkreader-mode", "dynamic");
    const ownedVariable = {
        type: "attributes",
        target: variableTarget,
        attributeName: "style",
        oldValue: "--darkreader-inline-color: red",
    };
    const siteStyle = {type: "attributes", target, attributeName: "style", oldValue: "--darkreader-inline-color: red"};
    target.style.setProperty("--darkreader-inline-color", "blue");
    const siteStyleAttribute = {type: "attributes", target, attributeName: "data-darkreader-mode", oldValue: null};
    target.setAttribute("data-darkreader-mode", "dynamic");
    const collisionStyle = window.document.createElement("style");
    collisionStyle.className = "darkreader darkreader--fallback";
    const collisionText = window.document.createTextNode("p { color: red; }");
    collisionStyle.append(collisionText);
    const collisionTarget = window.document.createElement("p");
    collisionTarget.className = "darkreader";
    collisionTarget.setAttribute("data-darkreader-mode", "dynamic");
    collisionTarget.style.setProperty("--darkreader-inline-color", "purple");
    const siteChild = window.document.createElement("article");
    const siteText = target.firstChild;
    const darkText = window.document.createTextNode("renderer");
    ownedDescendant.append(darkText);
    const records = [
        {type: "childList", target: window.document.head, addedNodes: [style], removedNodes: []},
        {type: "childList", target: style, addedNodes: [ownedDescendant], removedNodes: []},
        {type: "attributes", target: attributeOwner, attributeName: "data-darkreader-mode", oldValue: null},
        ownedVariable,
        siteStyle,
        {type: "attributes", target, attributeName: "title", oldValue: null},
        {type: "childList", target: window.document.body, addedNodes: [siteChild], removedNodes: []},
        {type: "childList", target: window.document.body, addedNodes: [style, siteChild], removedNodes: []},
        {type: "characterData", target: darkText},
        {type: "characterData", target: siteText},
        siteStyleAttribute,
        {type: "childList", target: window.document.head, addedNodes: [collisionStyle], removedNodes: []},
        {type: "characterData", target: collisionText},
        {type: "attributes", target: collisionTarget, attributeName: "class", oldValue: null},
        {type: "attributes", target: collisionTarget, attributeName: "data-darkreader-mode", oldValue: null},
        {type: "attributes", target: collisionTarget, attributeName: "style", oldValue: "--darkreader-inline-color: red"},
    ];

    observer.deliver(records);

    assert.deepEqual(observed, [
        siteStyle,
        records[5],
        records[6],
        records[7],
        records[9],
        siteStyleAttribute,
        records[11],
        records[12],
        records[13],
        records[14],
        records[15],
    ]);
    effect.dispose();
});

test("stale observer delivery disposes once and ignores later records", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const getObserver = useManualObserver(window);
    const {createAppliedEffect} = loadRuntime(window);
    let current = true;
    let disabled = 0;
    let observed = 0;
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {enable() {}, disable() { disabled++; }},
        isCurrent: () => current,
        onMutation: () => observed++,
    });
    const observer = getObserver();
    current = false;
    const record = {type: "childList", target: window.document.body, addedNodes: [], removedNodes: []};

    observer.deliver([record]);
    observer.deliver([record]);

    assert.equal(disabled, 1);
    assert.equal(observed, 0);
    assert.equal(observer.disconnected, true);
    effect.dispose();
});

test("reentrant refresh requests coalesce after output suspension", async (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let effect;
    let refreshes = 0;
    const renderer = {
        enable() {},
        refreshStylesheets() {
            refreshes++;
            if (refreshes === 1) {
                effect.refresh();
                effect.refresh();
            }
        },
        disable() {},
    };
    effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});

    effect.refresh();
    await Promise.resolve();

    assert.equal(refreshes, 2);
    effect.dispose();
});

test("reentrant disposal during output suspension never resumes a retired observer", () => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    const {createAppliedEffect} = loadRuntime(window);
    let effect;
    let suspends = 0;
    let resumes = 0;
    window.document.addEventListener("website-renderer-output-suspend", () => suspends++);
    window.document.addEventListener("website-renderer-output-resume", () => resumes++);
    const renderer = {
        enable() {},
        disable() {},
        refreshStylesheets() {},
    };
    effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});

    effect.withOutputSuspended(() => effect.dispose());
    assert.equal(suspends, 1);
    assert.equal(resumes, 0);
    window.close();
});

test("disposal during the suspend event prevents the renderer from starting afterward", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let effect;
    let enabled = 0;
    let disabled = 0;
    const renderer = {
        enable() { enabled++; },
        disable() { disabled++; },
    };
    let suspends = 0;
    let resumes = 0;
    window.document.addEventListener("website-renderer-output-suspend", () => {
        suspends++;
        if (suspends === 1) effect.dispose();
    });
    window.document.addEventListener("website-renderer-output-resume", () => resumes++);
    effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});

    effect.withOutputSuspended(() => assert.fail("the website read must be skipped after disposal"));

    assert.equal(enabled, 1);
    assert.equal(disabled, 1);
    assert.equal(suspends, 1);
    assert.equal(resumes, 0);
});

test("a failed suspend notification restores output state for a later refresh", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const dispatch = window.document.dispatchEvent.bind(window.document);
    const failure = new Error("suspend notification failed");
    let failNextSuspend = false;
    let enables = 0;
    let resumes = 0;
    window.document.dispatchEvent = (event) => {
        if (event.type === "website-renderer-output-suspend" && failNextSuspend) {
            failNextSuspend = false;
            throw failure;
        }
        return dispatch(event);
    };
    window.document.addEventListener("website-renderer-output-resume", () => resumes++);
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {enable() { enables++; }, disable() {}, refreshStylesheets() {}},
        isCurrent: () => true,
    });

    failNextSuspend = true;
    assert.throws(() => effect.withOutputSuspended(() => "website"), (error) => error === failure);
    assert.equal(effect.withOutputSuspended(() => "website"), "website");

    assert.equal(enables, 3);
    assert.equal(resumes, 2);
    effect.dispose();
});

test("a failed resume notification does not strand later refreshes", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const dispatch = window.document.dispatchEvent.bind(window.document);
    const failure = new Error("resume notification failed");
    let failNextResume = false;
    let enables = 0;
    window.document.dispatchEvent = (event) => {
        if (event.type === "website-renderer-output-resume" && failNextResume) {
            failNextResume = false;
            throw failure;
        }
        return dispatch(event);
    };
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {enable() { enables++; }, disable() {}, refreshStylesheets() {}},
        isCurrent: () => true,
    });

    failNextResume = true;
    assert.throws(() => effect.withOutputSuspended(() => "website"), (error) => error === failure);
    assert.equal(effect.withOutputSuspended(() => "website"), "website");

    assert.equal(enables, 3);
    effect.dispose();
});

test("a failed disposal suspension still retires the renderer", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const dispatch = window.document.dispatchEvent.bind(window.document);
    const failure = new Error("dispose suspension failed");
    let failNextSuspend = false;
    let enables = 0;
    let disables = 0;
    window.document.dispatchEvent = (event) => {
        if (event.type === "website-renderer-output-suspend" && failNextSuspend) {
            failNextSuspend = false;
            throw failure;
        }
        return dispatch(event);
    };
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {enable() { enables++; }, disable() { disables++; }},
        isCurrent: () => true,
    });

    failNextSuspend = true;
    assert.throws(() => effect.dispose(), (error) => error === failure);
    assert.equal(effect.refresh(), false);

    assert.equal(enables, 1);
    assert.equal(disables, 1);
});

test("authority invalidation disposes the effect before a later refresh", () => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    const {createAppliedEffect} = loadRuntime(window);
    let current = true;
    let enabled = 0;
    let disabled = 0;
    const renderer = {
        enable() { enabled++; },
        disable() { disabled++; },
    };
    const effect = createAppliedEffect({
        document: window.document,
        renderer,
        isCurrent: () => current,
    });
    current = false;

    effect.refresh();
    effect.refresh();
    assert.equal(enabled, 1);
    assert.equal(disabled, 1);
    window.close();
});

test("stale authority at construction does not start the renderer or observation", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let starts = 0;
    let enables = 0;
    let disables = 0;
    window.document.addEventListener("website-renderer-inline-style-start", () => starts++);

    const effect = createAppliedEffect({
        document: window.document,
        renderer: {
            enable() { enables++; },
            disable() { disables++; },
        },
        isCurrent: () => false,
    });

    assert.equal(starts, 0);
    assert.equal(enables, 0);
    assert.equal(disables, 0);
    assert.equal(effect.refresh(), false);
    effect.dispose();
});

test("stale authority still disposes a resource loader when inline cleanup throws", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const cleanupFailure = new Error("inline cleanup failed");
    const operationAbort = new window.AbortController();
    let loaderDisposals = 0;

    assert.throws(() => createAppliedEffect({
        document: window.document,
        renderer: {enable() {}, disable() {}},
        isCurrent: () => false,
        inlineStyles: {
            dispose() { throw cleanupFailure; },
        },
        resourceLoader: {
            dispose() {
                loaderDisposals++;
                operationAbort.abort();
            },
        },
    }), (error) => error === cleanupFailure);
    assert.equal(operationAbort.signal.aborted, true);
    assert.equal(loaderDisposals, 1);
});

test("authority expiring during inline lease setup completes partial cleanup after lease disposal throws", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const getObserver = useManualObserver(window);
    const {createAppliedEffect} = loadRuntime(window);
    const originalLeaseFactory = globalThis.WebsiteRenderer.createInlineStyleLease;
    const cleanupFailure = new Error("partial inline cleanup failed");
    const operationAbort = new window.AbortController();
    let current = true;
    let disposed = 0;
    let loaderDisposals = 0;
    let enabled = 0;
    let disabled = 0;
    let refreshed = 0;
    globalThis.WebsiteRenderer.createInlineStyleLease = () => {
        current = false;
        return {
            dispose() {
                disposed++;
                throw cleanupFailure;
            },
        };
    };
    t.after(() => {
        globalThis.WebsiteRenderer.createInlineStyleLease = originalLeaseFactory;
    });

    assert.throws(() => createAppliedEffect({
        document: window.document,
        renderer: {
            enable() { enabled++; },
            disable() { disabled++; },
            refreshStylesheets() { refreshed++; },
        },
        isCurrent: () => current,
        resourceLoader: {
            authorize: async () => true,
            fetch: async () => undefined,
            invalidate() {},
            dispose() {
                loaderDisposals++;
                operationAbort.abort();
            },
        },
    }), (error) => error === cleanupFailure);

    assert.equal(disposed, 1);
    assert.equal(getObserver().disconnected, true);
    assert.equal(operationAbort.signal.aborted, true);
    assert.equal(loaderDisposals, 1);
    assert.equal(enabled, 0);
    assert.equal(disabled, 0);
    assert.equal(refreshed, 0);
});

test("inline lease setup failure completes partial cleanup and preserves the setup error", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const getObserver = useManualObserver(window);
    const {createAppliedEffect} = loadRuntime(window);
    const originalLeaseFactory = globalThis.WebsiteRenderer.createInlineStyleLease;
    const failure = new Error("inline lease setup failed");
    const cleanupFailure = new Error("observer cleanup failed");
    const operationAbort = new window.AbortController();
    let loaderDisposals = 0;
    let enabled = 0;
    let disabled = 0;
    globalThis.WebsiteRenderer.createInlineStyleLease = () => {
        const observer = getObserver();
        const disconnect = observer.disconnect.bind(observer);
        observer.disconnect = () => {
            disconnect();
            throw cleanupFailure;
        };
        throw failure;
    };
    t.after(() => {
        globalThis.WebsiteRenderer.createInlineStyleLease = originalLeaseFactory;
    });

    assert.throws(() => createAppliedEffect({
        document: window.document,
        renderer: {
            enable() { enabled++; },
            disable() { disabled++; },
        },
        isCurrent: () => true,
        resourceLoader: {
            authorize: async () => true,
            fetch: async () => undefined,
            invalidate() {},
            dispose() {
                loaderDisposals++;
                operationAbort.abort();
            },
        },
    }), (error) => error === failure);

    assert.equal(getObserver().disconnected, true);
    assert.equal(operationAbort.signal.aborted, true);
    assert.equal(loaderDisposals, 1);
    assert.equal(enabled, 0);
    assert.equal(disabled, 0);
});

test("effect construction requires an explicit authority predicate", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    let starts = 0;
    let enables = 0;
    window.document.addEventListener("website-renderer-inline-style-start", () => starts++);

    assert.throws(() => createAppliedEffect({
        document: window.document,
        renderer: {
            enable() { enables++; },
            disable() {},
        },
    }), TypeError);
    assert.equal(starts, 0);
    assert.equal(enables, 0);
});
