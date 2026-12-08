import assert from "node:assert/strict";
import test from "node:test";
import {JSDOM} from "jsdom";
import {loadRuntime} from "./runtime-helpers.mjs";

const changeEvent = "website-renderer-inline-style-change";

function notify(element, propertyName = null) {
    const styleText = element.getAttribute("style");
    element.dispatchEvent(new element.ownerDocument.defaultView.CustomEvent(changeEvent, {
        bubbles: true,
        composed: true,
        detail: {action: "setProperty", propertyName, beforeStyle: styleText, afterStyle: styleText},
    }));
}

function ownershipFor(element, properties) {
    return {ownsStyleProperty: (owner, propertyName) => owner === element && properties.has(propertyName)};
}

test("disable reapplies an exact same-value and same-priority website write", (t) => {
    const window = new JSDOM("<!doctype html><p id='target'></p>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const property = "--darkreader-inline-color";
    const latest = "rgb(221, 210, 199)";
    target.style.setProperty(property, latest, "important");
    const lease = createInlineStyleLease({
        document: window.document,
        isCurrent: () => true,
        outputOwnership: ownershipFor(target, new Set([property])),
    });

    notify(target, property);
    target.style.removeProperty(property);
    lease.restoreLatest();

    assert.equal(target.style.getPropertyValue(property), latest);
    assert.equal(target.style.getPropertyPriority(property), "important");
    lease.dispose();
});

test("cssText replacement records removed and retained declarations", (t) => {
    const window = new JSDOM("<!doctype html><p id='target'></p>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    target.style.cssText = "color: rgb(1, 2, 3); border-top-color: red !important";
    const lease = createInlineStyleLease({
        document: window.document,
        isCurrent: () => true,
        outputOwnership: ownershipFor(target, new Set(["color"])),
    });
    target.style.cssText = "color: rgb(9, 8, 7) !important";
    notify(target);
    target.style.cssText = "";
    lease.restoreLatest();

    assert.equal(target.style.getPropertyValue("color"), "rgb(9, 8, 7)");
    assert.equal(target.style.getPropertyPriority("color"), "important");
    assert.equal(target.style.getPropertyValue("border-top-color"), "");
    lease.dispose();
});

test("a first whole-style removal records absence for owned declarations", (t) => {
    const window = new JSDOM("<!doctype html><p id='target'></p>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const property = "--darkreader-inline-color";
    target.style.setProperty(property, "renderer-generated");
    const lease = createInlineStyleLease({
        document: window.document,
        isCurrent: () => true,
        outputOwnership: ownershipFor(target, new Set([property])),
    });
    const beforeStyle = target.getAttribute("style");

    target.toggleAttribute("style");
    target.dispatchEvent(new window.CustomEvent(changeEvent, {
        bubbles: true,
        composed: true,
        detail: {action: "toggleAttribute", propertyName: null, beforeStyle, afterStyle: null},
    }));
    window.document.dispatchEvent(new window.Event("website-renderer-output-write-start"));
    target.style.setProperty(property, "renderer-generated");
    window.document.dispatchEvent(new window.Event("website-renderer-output-write-stop"));
    lease.restoreLatest();

    assert.equal(target.style.getPropertyValue(property), "");
    assert.equal(target.hasAttribute("style"), false);
    lease.dispose();
});

test("restoreLatest rethrows an undefined DOM restoration failure", (t) => {
    const window = new JSDOM("<!doctype html><p id='target'></p>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    target.style.setProperty("color", "red");
    const lease = createInlineStyleLease({
        document: window.document,
        isCurrent: () => true,
        outputOwnership: ownershipFor(target, new Set(["color"])),
    });
    notify(target, "color");
    target.style.setProperty("color", "blue");
    notify(target, "color");
    target.style.setProperty("color", "red");
    const stylePrototype = window.CSSStyleDeclaration.prototype;
    const originalDescriptor = Object.getOwnPropertyDescriptor(stylePrototype, "setProperty");
    Object.defineProperty(stylePrototype, "setProperty", {
        ...originalDescriptor,
        value() { throw undefined; },
    });

    let didThrow = false;
    let thrown;
    try {
        lease.restoreLatest();
    } catch (error) {
        didThrow = true;
        thrown = error;
    } finally {
        Object.defineProperty(stylePrototype, "setProperty", originalDescriptor);
    }

    assert.equal(didThrow, true);
    assert.equal(thrown, undefined);
    lease.dispose();
});

test("a website style-attribute removal stays removed after renderer cleanup", (t) => {
    const window = new JSDOM("<!doctype html><p id='target'></p>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const property = "--darkreader-inline-color";
    const lease = createInlineStyleLease({
        document: window.document,
        isCurrent: () => true,
        outputOwnership: ownershipFor(target, new Set([property])),
    });

    target.style.setProperty(property, "rgb(10, 20, 30)", "important");
    notify(target, property);
    target.removeAttribute("style");
    notify(target);
    target.style.setProperty(property, "rgb(40, 50, 60)", "important");
    target.style.removeProperty(property);

    assert.equal(target.hasAttribute("style"), true);
    lease.restoreLatest();

    assert.equal(target.hasAttribute("style"), false);
    assert.equal(target.style.getPropertyValue(property), "");
    lease.dispose();
});

test("events after authority invalidation cannot add restoration work", (t) => {
    const window = new JSDOM("<!doctype html><p id='target'></p>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createInlineStyleLease} = loadRuntime(window);
    let current = true;
    const target = window.document.getElementById("target");
    const lease = createInlineStyleLease({
        document: window.document,
        isCurrent: () => current,
        outputOwnership: ownershipFor(target, new Set(["color"])),
    });
    current = false;
    target.style.setProperty("color", "red", "important");
    notify(target, "color");
    target.style.removeProperty("color");
    lease.restoreLatest();

    assert.equal(target.style.getPropertyValue("color"), "");
    lease.dispose();
});

test("disposal aborts listeners attached to tracked owners", (t) => {
    const window = new JSDOM("<!doctype html><p id='target'></p>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const added = [];
    const addEventListener = target.addEventListener.bind(target);
    target.addEventListener = (type, listener, options) => {
        if (type === changeEvent) added.push([listener, options]);
        return addEventListener(type, listener, options);
    };
    const lease = createInlineStyleLease({
        document: window.document,
        isCurrent: () => true,
        outputOwnership: ownershipFor(target, new Set(["color"])),
    });

    notify(target, "color");
    target.remove();
    lease.dispose();

    assert.equal(added.length, 1);
    assert.equal(added[0][1].signal.aborted, true);
});

test("manual cleanup removes document and detached-owner listeners without AbortController", (t) => {
    const window = new JSDOM("<!doctype html><p id='target'></p>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    Object.defineProperty(window, "AbortController", {configurable: true, value: undefined});
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const removed = [];
    const nativeDocumentRemove = window.document.removeEventListener.bind(window.document);
    const nativeOwnerRemove = target.removeEventListener.bind(target);
    window.document.removeEventListener = function (type, listener, options) {
        if (type === changeEvent) removed.push("document");
        return Reflect.apply(nativeDocumentRemove, this, [type, listener, options]);
    };
    target.removeEventListener = function (type, listener, options) {
        if (type === changeEvent) removed.push("owner");
        return Reflect.apply(nativeOwnerRemove, this, [type, listener, options]);
    };
    const lease = createInlineStyleLease({
        document: window.document,
        isCurrent: () => true,
        outputOwnership: ownershipFor(target, new Set(["color"])),
    });

    target.style.setProperty("color", "red");
    notify(target, "color");
    target.remove();
    lease.dispose();

    assert.deepEqual(removed.sort(), ["document", "owner"]);
});

test("a failed stop notification still clears tracked restoration records", (t) => {
    const window = new JSDOM("<!doctype html><p id='target' style='color: red'></p>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const document = window.document;
    const nativeSetProperty = Object.getOwnPropertyDescriptor(
        window.CSSStyleDeclaration.prototype,
        "setProperty",
    ).value;
    let changeSignal;
    const addEventListener = target.addEventListener.bind(target);
    target.addEventListener = (type, listener, options) => {
        if (type === changeEvent) changeSignal = options.signal;
        return addEventListener(type, listener, options);
    };
    const lease = createInlineStyleLease({
        document,
        isCurrent: () => true,
        outputOwnership: ownershipFor(target, new Set(["color"])),
    });
    notify(target, "color");
    const dispatch = document.dispatchEvent.bind(document);
    const failure = new Error("stop notification failed");
    let failuresRemaining = 1;
    let stopAttempts = 0;
    document.dispatchEvent = (event) => {
        if (event.type === "website-renderer-inline-style-stop") {
            stopAttempts++;
            if (failuresRemaining > 0) {
                failuresRemaining--;
                throw failure;
            }
        }
        return dispatch(event);
    };

    try {
        assert.throws(() => lease.dispose(), (error) => error === failure);
        assert.equal(changeSignal.aborted, true);
        target.style.setProperty("color", "blue");
        lease.restoreLatest();
        assert.equal(target.style.getPropertyValue("color"), "blue");
        assert.equal(
            Object.getOwnPropertyDescriptor(window.CSSStyleDeclaration.prototype, "setProperty").value,
            nativeSetProperty,
        );
        lease.dispose();
        assert.equal(stopAttempts, 2);
    } finally {
        document.dispatchEvent = dispatch;
    }
});
