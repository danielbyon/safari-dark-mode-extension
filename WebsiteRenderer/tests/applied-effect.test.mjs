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
    const renderer = {
        enable() {
            const style = window.document.createElement("style");
            style.className = "darkreader";
            window.document.head.append(style);
        },
        disable() {
            window.document.querySelectorAll("style.darkreader").forEach((style) => style.remove());
        },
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
    const renderer = {
        enable() {
            calls++;
            if (calls === 2) {
                const style = window.document.createElement("style");
                style.className = "darkreader";
                window.document.head.append(style);
                throw failure;
            }
        },
        disable() {},
    };
    const effect = createAppliedEffect({
        document: window.document,
        renderer,
        isCurrent: () => true,
        onMutation: () => observed++,
    });

    assert.throws(() => effect.refresh(), (error) => error === failure);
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
    const renderer = {
        enable() {
            window.setTimeout(() => {
                const style = window.document.createElement("style");
                style.className = "darkreader";
                window.document.head.append(style);
                window.document.getElementById("target").style.setProperty(
                    "--darkreader-inline-color",
                    "rgb(100, 110, 120)",
                );
            }, 0);
        },
        disable() {},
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

test("dispose retires observation and restores inline values even when renderer cleanup throws", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());
    const {createAppliedEffect} = loadRuntime(window);
    const failure = new Error("renderer cleanup failed");
    const restoreFailure = new Error("style restoration failed");
    const stopFailure = new Error("style lease disposal failed");
    const operations = [];
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {
            enable() {},
            disable() {
                operations.push("renderer");
                throw failure;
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

    assert.throws(() => effect.dispose(), (error) => error === failure);
    effect.dispose();
    assert.deepEqual(operations, ["renderer", "restore", "stop"]);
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

test("mutation delivery filters owned output and forwards website records", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body><p id='site'>site</p></body></html>", {
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());
    const getObserver = useManualObserver(window);
    const {createAppliedEffect} = loadRuntime(window);
    const observed = [];
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {enable() {}, disable() {}},
        isCurrent: () => true,
        onMutation: (records) => observed.push(...records),
    });
    const observer = getObserver();
    const style = window.document.createElement("style");
    style.className = "darkreader";
    const ownedDescendant = window.document.createElement("span");
    style.append(ownedDescendant);
    const target = window.document.getElementById("site");
    const variableTarget = window.document.createElement("p");
    variableTarget.style.setProperty("--darkreader-inline-color", "blue");
    const ownedVariable = {
        type: "attributes",
        target: variableTarget,
        attributeName: "style",
        oldValue: "--darkreader-inline-color: red",
    };
    const siteStyle = {type: "attributes", target, attributeName: "style", oldValue: "color: red"};
    target.style.setProperty("--darkreader-inline-color", "blue");
    target.style.setProperty("color", "blue");
    const siteChild = window.document.createElement("article");
    const siteText = target.firstChild;
    const darkText = window.document.createTextNode("renderer");
    ownedDescendant.append(darkText);
    const records = [
        {type: "childList", target: window.document.head, addedNodes: [style], removedNodes: []},
        {type: "childList", target: style, addedNodes: [ownedDescendant], removedNodes: []},
        {type: "attributes", target, attributeName: "data-darkreader-mode", oldValue: null},
        ownedVariable,
        siteStyle,
        {type: "attributes", target, attributeName: "title", oldValue: null},
        {type: "childList", target: window.document.body, addedNodes: [siteChild], removedNodes: []},
        {type: "childList", target: window.document.body, addedNodes: [style, siteChild], removedNodes: []},
        {type: "characterData", target: darkText},
        {type: "characterData", target: siteText},
    ];

    observer.deliver(records);

    assert.deepEqual(observed, [siteStyle, records[5], records[6], records[7], records[9]]);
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
    let enables = 0;
    const renderer = {
        enable() {
            enables++;
            if (enables === 2) {
                effect.refresh();
                effect.refresh();
            }
        },
        disable() {},
    };
    effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});

    effect.refresh();
    await Promise.resolve();

    assert.equal(enables, 3);
    effect.dispose();
});

test("reentrant disposal during output never resumes a retired observer", () => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {runScripts: "outside-only"}).window;
    const {createAppliedEffect} = loadRuntime(window);
    let effect;
    let calls = 0;
    let suspends = 0;
    let resumes = 0;
    window.document.addEventListener("website-renderer-output-suspend", () => suspends++);
    window.document.addEventListener("website-renderer-output-resume", () => resumes++);
    const renderer = {
        enable() {
            calls++;
            if (calls === 2) effect.dispose();
        },
        disable() {},
    };
    effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});

    effect.refresh();
    assert.equal(suspends, 2);
    assert.equal(resumes, 1);
    effect.dispose();
    assert.equal(resumes, 1);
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
        if (suspends === 2) effect.dispose();
    });
    window.document.addEventListener("website-renderer-output-resume", () => resumes++);
    effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});

    effect.refresh();

    assert.equal(enabled, 1);
    assert.equal(disabled, 1);
    assert.equal(suspends, 2);
    assert.equal(resumes, 1);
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
        renderer: {enable() { enables++; }, disable() {}},
        isCurrent: () => true,
    });

    failNextSuspend = true;
    assert.throws(() => effect.refresh(), (error) => error === failure);
    assert.equal(effect.refresh(), true);

    assert.equal(enables, 2);
    assert.equal(resumes, 3);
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
        renderer: {enable() { enables++; }, disable() {}},
        isCurrent: () => true,
    });

    failNextResume = true;
    assert.throws(() => effect.refresh(), (error) => error === failure);
    assert.equal(effect.refresh(), true);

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
