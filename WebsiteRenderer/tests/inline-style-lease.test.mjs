import assert from "node:assert/strict";
import test from "node:test";
import {JSDOM} from "jsdom";
import {loadRuntime} from "./runtime-helpers.mjs";

const changeEvent = "website-renderer-inline-style-change";

function notify(element, propertyName = null) {
    element.dispatchEvent(new element.ownerDocument.defaultView.CustomEvent(changeEvent, {
        bubbles: true,
        detail: {propertyName},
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

test("disposal removes listeners attached to tracked owners", (t) => {
    const window = new JSDOM("<!doctype html><p id='target'></p>", {runScripts: "outside-only"}).window;
    t.after(() => window.close());
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const added = [];
    const removed = [];
    const addEventListener = target.addEventListener.bind(target);
    const removeEventListener = target.removeEventListener.bind(target);
    target.addEventListener = (type, listener, options) => {
        if (type === changeEvent) added.push([listener, options]);
        return addEventListener(type, listener, options);
    };
    target.removeEventListener = (type, listener, options) => {
        if (type === changeEvent) removed.push([listener, options]);
        return removeEventListener(type, listener, options);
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
    assert.deepEqual(removed, added);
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
    const ownerRemovals = [];
    const documentRemovals = [];
    const removeEventListener = target.removeEventListener.bind(target);
    const removeDocumentListener = document.removeEventListener.bind(document);
    target.removeEventListener = (type, listener, options) => {
        if (type === changeEvent) ownerRemovals.push([listener, options]);
        return removeEventListener(type, listener, options);
    };
    const lease = createInlineStyleLease({
        document,
        isCurrent: () => true,
        outputOwnership: ownershipFor(target, new Set(["color"])),
    });
    notify(target, "color");
    document.removeEventListener = (type, listener, options) => {
        if (type === changeEvent) documentRemovals.push([listener, options]);
        return removeDocumentListener(type, listener, options);
    };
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
        assert.equal(ownerRemovals.length, 1);
        assert.equal(documentRemovals.length, 1);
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
        document.removeEventListener = removeDocumentListener;
    }
});
