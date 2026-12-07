import assert from "node:assert/strict";
import test from "node:test";
import {JSDOM} from "jsdom";
import {loadRuntime} from "./runtime-helpers.mjs";

const changeEvent = "website-renderer-inline-style-change";
const startEvent = "website-renderer-inline-style-start";
const stopEvent = "website-renderer-inline-style-stop";
let importId = 0;

async function page(t) {
    const window = new JSDOM("<!doctype html><html><head></head><body><p id='target'></p></body></html>", {
        runScripts: "outside-only",
    }).window;
    const names = ["document", "HTMLElement", "SVGElement", "MathMLElement", "CSSStyleDeclaration", "Element", "CustomEvent"];
    const previous = new Map(names.map((name) => [name, Object.getOwnPropertyDescriptor(globalThis, name)]));
    for (const name of names) {
        Object.defineProperty(globalThis, name, {
            configurable: true,
            value: name === "document" ? window.document : window[name],
        });
    }
    await import(new URL(`../main-world/inline-style-bridge.js?test=${++importId}`, import.meta.url));
    t.after(() => {
        window.document.dispatchEvent(new window.Event(stopEvent));
        for (const [name, descriptor] of previous) {
            if (descriptor) {
                Object.defineProperty(globalThis, name, descriptor);
            } else {
                delete globalThis[name];
            }
        }
        window.close();
    });
    return window;
}

test("a retained detached owner keeps its latest authored inline value for restoration", async (t) => {
    const window = await page(t);
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const nativeSetProperty = Object.getOwnPropertyDescriptor(
        window.CSSStyleDeclaration.prototype,
        "setProperty",
    ).value;
    const lease = createInlineStyleLease({document: window.document, isCurrent: () => true});

    target.style.setProperty("color", "rgb(10, 20, 30)", "important");
    target.remove();
    target.style.setProperty("color", "rgb(40, 50, 60)", "important");
    Reflect.apply(nativeSetProperty, target.style, ["color", "rgb(10, 20, 30)", "important"]);
    lease.restoreLatest();

    assert.equal(target.style.getPropertyValue("color"), "rgb(40, 50, 60)");
    assert.equal(target.style.getPropertyPriority("color"), "important");
    lease.dispose();
});

test("disable preserves an exact website write and removes untouched renderer output", async (t) => {
    const window = await page(t);
    const {createAppliedEffect} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const authoredProperty = "--darkreader-inline-color";
    const untouchedProperty = "--darkreader-inline-bgcolor";
    const authoredValue = "rgb(100, 110, 120)";
    const authoredPriority = "important";
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {
            enable() {
                target.style.setProperty(authoredProperty, authoredValue, authoredPriority);
                target.style.setProperty(untouchedProperty, "rgb(80, 90, 100)");
            },
            disable() {
                target.style.removeProperty(authoredProperty);
                target.style.removeProperty(untouchedProperty);
            },
        },
        isCurrent: () => true,
    });

    target.style.setProperty(
        authoredProperty,
        target.style.getPropertyValue(authoredProperty),
        target.style.getPropertyPriority(authoredProperty),
    );
    effect.dispose();

    assert.equal(target.style.getPropertyValue(authoredProperty), authoredValue);
    assert.equal(target.style.getPropertyPriority(authoredProperty), authoredPriority);
    assert.equal(target.style.getPropertyValue(untouchedProperty), "");
});

test("a shadow-root owner stays tracked after its latest write detaches it", async (t) => {
    const window = await page(t);
    const {createInlineStyleLease} = loadRuntime(window);
    const host = window.document.createElement("div");
    const root = host.attachShadow({mode: "open"});
    const target = window.document.createElement("p");
    const nativeSetProperty = Object.getOwnPropertyDescriptor(
        window.CSSStyleDeclaration.prototype,
        "setProperty",
    ).value;
    root.append(target);
    window.document.body.append(host);
    const lease = createInlineStyleLease({document: window.document, isCurrent: () => true});

    target.style.setProperty("color", "rgb(10, 20, 30)", "important");
    target.remove();
    target.style.setProperty("color", "rgb(40, 50, 60)", "important");
    Reflect.apply(nativeSetProperty, target.style, ["color", "rgb(10, 20, 30)", "important"]);
    lease.restoreLatest();

    assert.equal(target.style.getPropertyValue("color"), "rgb(40, 50, 60)");
    assert.equal(target.style.getPropertyPriority("color"), "important");
    lease.dispose();
});

test("cached declarations map to their owner and notify listeners synchronously", async (t) => {
    const window = await page(t);
    const target = window.document.getElementById("target");
    const declaration = target.style;
    const nativeSetProperty = Object.getOwnPropertyDescriptor(
        window.CSSStyleDeclaration.prototype,
        "setProperty",
    ).value;
    let notification;
    target.addEventListener(changeEvent, (event) => {
        notification = event;
        target.dataset.received = "yes";
    });
    window.document.dispatchEvent(new window.Event(startEvent));

    declaration.setProperty("color", "rgb(9, 8, 7)", "important");

    assert.equal(target.dataset.received, "yes");
    assert.equal(notification.target, target);
    assert.deepEqual({...notification.detail}, {action: "setProperty", propertyName: "color"});
    window.document.dispatchEvent(new window.Event(stopEvent));
    assert.equal(
        Object.getOwnPropertyDescriptor(window.CSSStyleDeclaration.prototype, "setProperty").value,
        nativeSetProperty,
    );
});

test("a native failure is propagated without an inline-style hint", async (t) => {
    const window = await page(t);
    const target = window.document.getElementById("target");
    const declaration = target.style;
    let notifications = 0;
    target.addEventListener(changeEvent, () => notifications++);
    window.document.dispatchEvent(new window.Event(startEvent));
    const wrappedSetProperty = Object.getOwnPropertyDescriptor(
        window.CSSStyleDeclaration.prototype,
        "setProperty",
    ).value;

    assert.throws(() => Reflect.apply(wrappedSetProperty, {}, ["color", "red"]), {name: "TypeError"});
    declaration.setProperty("color", "red");
    assert.equal(notifications, 1);
    window.document.dispatchEvent(new window.Event(stopEvent));
});

test("output suspension filters renderer variables and keeps website writes visible", async (t) => {
    const window = await page(t);
    const target = window.document.getElementById("target");
    const details = [];
    target.addEventListener(changeEvent, (event) => details.push({...event.detail}));
    window.document.dispatchEvent(new window.Event(startEvent));
    window.document.dispatchEvent(new window.Event("website-renderer-output-suspend"));

    target.style.setProperty("--darkreader-inline-color", "rgb(100, 110, 120)", "important");
    target.style.setProperty("color", "rgb(20, 30, 40)", "important");

    assert.deepEqual(details, [{action: "setProperty", propertyName: "color"}]);
    window.document.dispatchEvent(new window.Event("website-renderer-output-resume"));
    target.style.setProperty("--darkreader-inline-color", "rgb(80, 90, 100)", "important");
    assert.equal(details.length, 2);
    window.document.dispatchEvent(new window.Event(stopEvent));
});

test("direct property setters and cssText replacement send declaration hints", async (t) => {
    const window = await page(t);
    const target = window.document.getElementById("target");
    const setterValues = new WeakMap();
    Object.defineProperty(window.CSSStyleDeclaration.prototype, "cssFloat", {
        configurable: true,
        set(value) { setterValues.set(this, value); },
    });
    const details = [];
    target.addEventListener(changeEvent, (event) => details.push({...event.detail}));
    window.document.dispatchEvent(new window.Event(startEvent));

    target.style.cssFloat = "left";
    target.style.cssText = "color: rgb(4, 5, 6) !important";

    assert.deepEqual(details, [
        {action: "property", propertyName: "float"},
        {action: "property", propertyName: null},
    ]);
    assert.equal(setterValues.get(target.style), "left");
    window.document.dispatchEvent(new window.Event(stopEvent));
});

test("a page replacement made during the lease is not overwritten on stop", async (t) => {
    const window = await page(t);
    const target = window.document.getElementById("target");
    const nativeSetProperty = Object.getOwnPropertyDescriptor(
        window.CSSStyleDeclaration.prototype,
        "setProperty",
    ).value;
    window.document.dispatchEvent(new window.Event(startEvent));
    const siteWrapper = function (...args) {
        return Reflect.apply(nativeSetProperty, this, args);
    };
    Object.defineProperty(window.CSSStyleDeclaration.prototype, "setProperty", {
        configurable: true,
        writable: true,
        value: siteWrapper,
    });

    window.document.dispatchEvent(new window.Event(stopEvent));

    assert.equal(Object.getOwnPropertyDescriptor(window.CSSStyleDeclaration.prototype, "setProperty").value, siteWrapper);
    target.style.setProperty("color", "red");
    assert.equal(target.style.getPropertyValue("color"), "red");
});
