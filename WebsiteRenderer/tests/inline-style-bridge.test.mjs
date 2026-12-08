import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import test from "node:test";
import {JSDOM} from "jsdom";
import {loadRuntime} from "./runtime-helpers.mjs";

const changeEvent = "website-renderer-inline-style-change";
const startEvent = "website-renderer-inline-style-start";
const stopEvent = "website-renderer-inline-style-stop";
const outputWriteStartEvent = "website-renderer-output-write-start";
const outputWriteStopEvent = "website-renderer-output-write-stop";
const stylesheetReplacedEvent = "website-renderer-stylesheet-replaced";
const cssomChangeEvent = "website-renderer-cssom-change";
const openShadowRootEvent = "website-renderer-open-shadow-root";
const candidateRenderer = process.env.RENDERER_UNDER_TEST
    ? await readFile(process.env.RENDERER_UNDER_TEST, "utf8")
    : null;
let importId = 0;
const nativeDescriptorsByWindow = new WeakMap();

async function installBridgeScript() {
    await import(new URL(`../main-world/inline-style-bridge.js?test=${++importId}`, import.meta.url));
}

async function page(t, url = "http://localhost/bridge.html", beforeBridgeInstall) {
    const window = new JSDOM("<!doctype html><html><head></head><body><p id='target'></p></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
        url,
    }).window;
    window.SVGStyleElement ??= class extends window.SVGElement {};
    window.SVGTextElement ??= class extends window.SVGElement {};
    const names = ["document", "Array", "Document", "ShadowRoot", "CSSGroupingRule", "CSSStyleRule", "HTMLElement", "SVGElement", "MathMLElement", "CSSStyleDeclaration", "CSSStyleSheet", "Element", "CustomEvent"];
    const previous = new Map(names.map((name) => [name, Object.getOwnPropertyDescriptor(globalThis, name)]));
    for (const name of names) {
        Object.defineProperty(globalThis, name, {
            configurable: true,
            value: name === "document" ? window.document : window[name],
        });
    }
    nativeDescriptorsByWindow.set(window, {
        setProperty: Object.getOwnPropertyDescriptor(window.CSSStyleDeclaration.prototype, "setProperty").value,
        replace: Object.getOwnPropertyDescriptor(window.CSSStyleSheet.prototype, "replace"),
    });
    beforeBridgeInstall?.(window);
    await installBridgeScript();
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

test("retirement ignores public START until a fresh bridge script is installed", async (t) => {
    const listenerAdds = [];
    const listenerRemovals = [];
    const window = await page(t, undefined, (pageWindow) => {
        const nativeAdd = pageWindow.document.addEventListener;
        const nativeRemove = pageWindow.document.removeEventListener;
        pageWindow.document.addEventListener = function (type, listener, options) {
            if ([stopEvent, outputWriteStartEvent, outputWriteStopEvent].includes(type)) {
                listenerAdds.push({type, listener});
            }
            return Reflect.apply(nativeAdd, this, [type, listener, options]);
        };
        pageWindow.document.removeEventListener = function (type, listener, options) {
            if ([stopEvent, outputWriteStartEvent, outputWriteStopEvent].includes(type)) {
                listenerRemovals.push({type, listener});
            }
            return Reflect.apply(nativeRemove, this, [type, listener, options]);
        };
    });
    const target = window.document.getElementById("target");
    const prototype = window.CSSStyleDeclaration.prototype;
    const nativeSetProperty = nativeDescriptorsByWindow.get(window).setProperty;
    const initialBridgeSetProperty = Object.getOwnPropertyDescriptor(prototype, "setProperty").value;
    const notifications = [];
    target.addEventListener(changeEvent, (event) => notifications.push(event));

    window.document.dispatchEvent(new window.Event(startEvent));
    window.document.dispatchEvent(new window.Event(stopEvent));
    assert.equal(Object.getOwnPropertyDescriptor(prototype, "setProperty").value, nativeSetProperty);
    assert.equal(listenerAdds.length, 3);
    assert.equal(listenerRemovals.length, 3);
    assert.deepEqual(listenerRemovals.map(({type}) => type).sort(), listenerAdds.map(({type}) => type).sort());
    for (const {type, listener} of listenerAdds) {
        assert.ok(listenerRemovals.some((entry) => entry.type === type && entry.listener === listener));
    }

    window.document.dispatchEvent(new window.Event(startEvent));
    assert.equal(Object.getOwnPropertyDescriptor(prototype, "setProperty").value, nativeSetProperty);
    assert.equal(listenerAdds.length, 3);
    target.style.setProperty("color", "rgb(1, 2, 3)");
    assert.equal(notifications.length, 0);

    await installBridgeScript();
    const freshBridgeSetProperty = Object.getOwnPropertyDescriptor(prototype, "setProperty").value;
    assert.notEqual(freshBridgeSetProperty, nativeSetProperty);
    assert.notEqual(freshBridgeSetProperty, initialBridgeSetProperty);
    assert.equal(listenerAdds.length, 6);
    target.style.setProperty("color", "rgb(4, 5, 6)");
    assert.equal(notifications.length, 1);
});

test("a retained detached owner keeps its latest authored inline value for restoration", async (t) => {
    const window = await page(t);
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const nativeSetProperty = nativeDescriptorsByWindow.get(window).setProperty;
    const nativeAddEventListener = target.addEventListener;
    let changeSignal;
    target.addEventListener = function (type, listener, options) {
        if (type === "website-renderer-inline-style-change" && options && typeof options === "object") {
            changeSignal = options.signal;
        }
        return Reflect.apply(nativeAddEventListener, this, [type, listener, options]);
    };
    const lease = createInlineStyleLease({
        document: window.document,
        isCurrent: () => true,
        outputOwnership: {ownsStyleProperty: (element, name) => element === target && name === "color"},
    });

    target.style.setProperty("color", "rgb(10, 20, 30)", "important");
    target.remove();
    target.style.setProperty("color", "rgb(40, 50, 60)", "important");
    Reflect.apply(nativeSetProperty, target.style, ["color", "rgb(10, 20, 30)", "important"]);
    lease.restoreLatest();

    assert.equal(target.style.getPropertyValue("color"), "rgb(40, 50, 60)");
    assert.equal(target.style.getPropertyPriority("color"), "important");
    lease.dispose();
    assert.equal(changeSignal?.aborted, true);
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
            outputOwnership: {
                ownsStyleProperty: (element, name) => element === target &&
                    (name === authoredProperty || name === untouchedProperty),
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

test("CSSStyleSheet.replace chains the native result and notifies after success", async (t) => {
    const window = await page(t);
    const style = window.document.createElement("style");
    window.document.head.append(style);
    const sheet = style.sheet;
    assert.ok(sheet);
    const prototype = window.CSSStyleSheet.prototype;
    const original = nativeDescriptorsByWindow.get(window).replace;
    const value = {completed: true};
    const nativePromise = window.Promise.resolve(value);
    let receiver;
    let argumentsReceived;
    window.document.dispatchEvent(new window.Event(stopEvent));
    Object.defineProperty(prototype, "replace", {
        configurable: true,
        writable: true,
        value(...args) {
            receiver = this;
            argumentsReceived = args;
            return nativePromise;
        },
    });
    await installBridgeScript();
    const notifications = [];
    window.document.addEventListener(stylesheetReplacedEvent, (event) => {
        notifications.push(event.detail);
    });
    try {
        const returned = sheet.replace("p { color: red; }", "second argument");
        assert.notEqual(returned, nativePromise);
        assert.equal(await returned, value);
        assert.equal(receiver, sheet);
        assert.deepEqual(argumentsReceived, ["p { color: red; }", "second argument"]);
        assert.equal(notifications.length, 1);
        assert.equal(notifications[0].sheet, undefined);
        assert.equal(notifications[0].address.root, "document");
        assert.ok(Array.isArray(notifications[0].address.ownerPath));
    } finally {
        window.document.dispatchEvent(new window.Event(stopEvent));
        if (original) {
            Object.defineProperty(prototype, "replace", original);
        } else {
            delete prototype.replace;
        }
    }
});

test("CSSStyleSheet.replace preserves synchronous exceptions and rejection reasons", async (t) => {
    const window = await page(t);
    const sheet = new window.CSSStyleSheet();
    const prototype = window.CSSStyleSheet.prototype;
    const original = nativeDescriptorsByWindow.get(window).replace;
    const failure = new Error("native replacement failed");
    let nativePromise;
    window.document.dispatchEvent(new window.Event(stopEvent));
    Object.defineProperty(prototype, "replace", {
        configurable: true,
        writable: true,
        value(argument) {
            if (argument === "throw") {
                throw failure;
            }
            nativePromise = window.Promise.reject(failure);
            return nativePromise;
        },
    });
    await installBridgeScript();
    const notifications = [];
    window.document.addEventListener(stylesheetReplacedEvent, (event) => notifications.push(event));
    try {
        assert.throws(() => sheet.replace("throw"), (error) => error === failure);
        const returned = sheet.replace("reject");
        const nativeHandled = assert.rejects(nativePromise, (error) => error === failure);
        const returnedHandled = assert.rejects(returned, (error) => error === failure);
        assert.notEqual(returned, nativePromise);
        await Promise.all([nativeHandled, returnedHandled]);
        assert.deepEqual(notifications, []);
    } finally {
        window.document.dispatchEvent(new window.Event(stopEvent));
        if (original) {
            Object.defineProperty(prototype, "replace", original);
        } else {
            delete prototype.replace;
        }
    }
});

test("CSSOM notices cover adopted-list edits, open shadow roots, output suppression, and reactivation", async (t) => {
    let adopted = [];
    let originalDescriptors;
    const window = await page(t, undefined, (pageWindow) => {
        adopted = new pageWindow.Array();
        Object.defineProperty(pageWindow.Document.prototype, "adoptedStyleSheets", {
            configurable: true,
            get() {
                return this._adoptedStyleSheets ?? adopted;
            },
            set(value) {
                const current = this._adoptedStyleSheets ?? adopted;
                current.length = 0;
                for (let index = 0; index < value.length; index++) current[index] = value[index];
                this._adoptedStyleSheets = current;
            },
        });
        originalDescriptors = {
            insertRule: Object.getOwnPropertyDescriptor(pageWindow.CSSStyleSheet.prototype, "insertRule"),
            arrayReverse: Object.getOwnPropertyDescriptor(pageWindow.Array.prototype, "reverse"),
            attachShadow: Object.getOwnPropertyDescriptor(pageWindow.Element.prototype, "attachShadow"),
            adoption: Object.getOwnPropertyDescriptor(pageWindow.Document.prototype, "adoptedStyleSheets"),
        };
    });
    const {document} = window;
    const cssomEvents = [];
    const shadowAddresses = [];
    document.addEventListener(cssomChangeEvent, (event) => cssomEvents.push(event.detail));
    document.addEventListener(openShadowRootEvent, (event) => shadowAddresses.push(event.detail.address));

    const siteStyle = document.createElement("style");
    document.head.append(siteStyle);
    const siteSheet = siteStyle.sheet;
    assert.ok(siteSheet);
    assert.equal(siteSheet.insertRule("p { color: red; }"), 0);
    assert.equal(cssomEvents.length, 1);
    assert.equal(cssomEvents[0].sheet, undefined);
    assert.equal(cssomEvents[0].address.root, "document");
    assert.ok(Array.isArray(cssomEvents[0].address.ownerPath));

    document.dispatchEvent(new window.Event(outputWriteStartEvent));
    siteSheet.insertRule("p { color: blue; }", 1);
    document.dispatchEvent(new window.Event(outputWriteStopEvent));
    assert.equal(cssomEvents.length, 1);

    const secondStyle = document.createElement("style");
    document.head.append(secondStyle);
    const secondSheet = secondStyle.sheet;
    const retainedBeforeAssignment = document.adoptedStyleSheets;
    document.adoptedStyleSheets = new window.Array(siteSheet, secondSheet);
    const retainedList = document.adoptedStyleSheets;
    assert.equal(retainedList, retainedBeforeAssignment);
    assert.equal(Array.isArray(retainedList), true);
    retainedList.reverse();
    assert.equal(cssomEvents.length, 3);
    retainedList[0] = siteSheet;
    assert.equal(cssomEvents.length, 4);
    retainedList.length = 1;
    assert.equal(cssomEvents.length, 5);

    const host = document.createElement("div");
    document.body.append(host);
    const shadow = host.attachShadow({mode: "open"});
    assert.equal(shadowAddresses.length, 1);
    assert.equal(shadowAddresses[0].root, "shadow");
    assert.ok(Array.isArray(shadowAddresses[0].hostPath));
    const shadowStyle = document.createElement("style");
    shadow.append(shadowStyle);
    assert.equal(shadowStyle.sheet.insertRule("p { color: green; }"), 0);
    assert.equal(cssomEvents.at(-1).sheet, undefined);
    assert.equal(cssomEvents.at(-1).address.root, "shadow");
    assert.ok(Array.isArray(cssomEvents.at(-1).address.hostPath));

    const nestedHost = document.createElement("section");
    shadow.append(nestedHost);
    const nestedShadow = nestedHost.attachShadow({mode: "open"});
    const nestedHostPath = Array.prototype.indexOf.call(shadow.childNodes, nestedHost);
    assert.deepEqual(shadowAddresses.at(-1).rootPath, [shadowAddresses[0].hostPath, [nestedHostPath]]);
    const nestedStyle = document.createElement("style");
    nestedShadow.append(nestedStyle);
    nestedStyle.sheet.insertRule("p { color: purple; }");
    assert.deepEqual(cssomEvents.at(-1).address.rootPath, shadowAddresses.at(-1).rootPath);
    assert.ok(Array.isArray(cssomEvents.at(-1).address.ownerPath));

    const eventCountBeforeRetirement = cssomEvents.length;
    document.dispatchEvent(new window.Event(stopEvent));
    assert.deepEqual(Object.getOwnPropertyDescriptor(window.CSSStyleSheet.prototype, "insertRule"), originalDescriptors.insertRule);
    assert.deepEqual(Object.getOwnPropertyDescriptor(window.Array.prototype, "reverse"), originalDescriptors.arrayReverse);
    assert.deepEqual(Object.getOwnPropertyDescriptor(window.Element.prototype, "attachShadow"), originalDescriptors.attachShadow);
    assert.deepEqual(Object.getOwnPropertyDescriptor(window.Document.prototype, "adoptedStyleSheets"), originalDescriptors.adoption);
    retainedList.push(secondSheet);
    assert.equal(cssomEvents.length, eventCountBeforeRetirement);

    await installBridgeScript();
    retainedList.reverse();
    assert.equal(cssomEvents.length, eventCountBeforeRetirement + 1);
});

test("pending replacement notifications retire with their renderer effect", async (t) => {
    const window = await page(t);
    const sheet = new window.CSSStyleSheet();
    const prototype = window.CSSStyleSheet.prototype;
    const original = nativeDescriptorsByWindow.get(window).replace;
    let complete;
    const nativePromise = new window.Promise((resolve) => {
        complete = resolve;
    });
    let refreshCount = 0;
    window.document.dispatchEvent(new window.Event(stopEvent));
    Object.defineProperty(prototype, "replace", {
        configurable: true,
        writable: true,
        value() {
            return nativePromise;
        },
    });
    await installBridgeScript();
    const {createAppliedEffect} = loadRuntime(window);
    const effect = createAppliedEffect({
        document: window.document,
        renderer: {
            enable() {},
            disable() {},
            refreshStylesheets() {
                refreshCount++;
            },
            outputOwnership: {
                isOwnedNode: () => false,
                ownsAttribute: () => false,
                ownsStyleProperty: () => false,
                clear() {},
            },
        },
        isCurrent: () => true,
    });

    try {
        const returned = sheet.replace("p { color: blue; }");
        assert.notEqual(returned, nativePromise);
        effect.dispose();
        complete(sheet);
        assert.equal(await returned, sheet);
        assert.equal(refreshCount, 0);
    } finally {
        if (original) {
            Object.defineProperty(prototype, "replace", original);
        } else {
            delete prototype.replace;
        }
    }
});

test("stylesheet notification failures do not reject successful website replacement", async (t) => {
    const window = await page(t);
    const style = window.document.createElement("style");
    window.document.head.append(style);
    const sheet = style.sheet;
    assert.ok(sheet);
    const prototype = window.CSSStyleSheet.prototype;
    const original = nativeDescriptorsByWindow.get(window).replace;
    const nativePromise = window.Promise.resolve(sheet);
    const notificationFailure = new Error("stylesheet notification failed");
    let notificationCount = 0;
    window.document.dispatchEvent(new window.Event(stopEvent));
    Object.defineProperty(prototype, "replace", {
        configurable: true,
        writable: true,
        value() {
            return nativePromise;
        },
    });
    await installBridgeScript();
    const originalDispatchEvent = window.document.dispatchEvent;
    window.document.dispatchEvent = function (event) {
        if (event.type === stylesheetReplacedEvent) {
            notificationCount++;
            throw notificationFailure;
        }
        return Reflect.apply(originalDispatchEvent, this, [event]);
    };

    try {
        const returned = sheet.replace("p { color: green; }");
        assert.notEqual(returned, nativePromise);
        assert.equal(await returned, sheet);
        assert.equal(notificationCount, 1);
    } finally {
        window.document.dispatchEvent = originalDispatchEvent;
        window.document.dispatchEvent(new window.Event(stopEvent));
        if (original) {
            Object.defineProperty(prototype, "replace", original);
        } else {
            delete prototype.replace;
        }
    }
});

const candidateRendererTest = candidateRenderer ? test : test.skip;
candidateRendererTest("exact-write provenance survives appearance suspension, resumption, and disposal", async (t) => {
    const window = await page(t);
    window.eval(candidateRenderer);
    const {createAppliedEffect} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const websiteStyle = window.document.createElement("style");
    websiteStyle.textContent = "#target { background-color: rgb(240, 240, 240); }";
    window.document.head.append(websiteStyle);
    target.style.setProperty("color", "rgb(10, 20, 30)");
    const websiteSheet = websiteStyle.sheet;
    const websiteRules = [...websiteSheet.cssRules].map((rule) => rule.cssText);
    const baseline = window.getComputedStyle(target).color;
    const renderer = window.DarkReader;
    const effect = createAppliedEffect({document: window.document, renderer, isCurrent: () => true});
    await new Promise((resolve) => window.requestAnimationFrame(resolve));
    const property = "--darkreader-inline-color";
    const marker = "data-darkreader-inline-color";
    const authoredValue = target.style.getPropertyValue(property);
    const authoredPriority = target.style.getPropertyPriority(property);
    assert.notEqual(authoredValue, "");
    assert.equal(target.hasAttribute(marker), true);
    const transformed = window.getComputedStyle(target).color;
    assert.notEqual(transformed, baseline);

    // This setter call is the only evidence that the page authored this exact value.
    let changeNotifications = 0;
    window.document.addEventListener(changeEvent, () => changeNotifications++);
    target.style.setProperty(property, authoredValue, authoredPriority);
    let suspended;
    effect.withOutputSuspended(() => {
        suspended = {
            color: window.getComputedStyle(target).color,
            inlineValue: target.style.getPropertyValue(property),
            inlinePriority: target.style.getPropertyPriority(property),
            markerPresent: target.hasAttribute(marker),
            ownedStyles: [...window.document.querySelectorAll("*")]
                .filter((node) => renderer.outputOwnership.isOwnedNode(node)).length,
        };
    });

    assert.equal(suspended.color, baseline);
    assert.equal(suspended.inlineValue, authoredValue);
    assert.equal(suspended.inlinePriority, authoredPriority);
    assert.equal(suspended.markerPresent, false);
    assert.equal(suspended.ownedStyles, 0);
    assert.equal(changeNotifications, 1);
    assert.equal(window.getComputedStyle(target).color, transformed);
    assert.equal(target.hasAttribute(marker), true);
    assert.ok([...window.document.querySelectorAll("*")]
        .some((node) => renderer.outputOwnership.isOwnedNode(node)));

    effect.dispose();
    assert.equal(target.style.getPropertyValue(property), authoredValue);
    assert.equal(target.style.getPropertyPriority(property), authoredPriority);
    assert.equal(target.hasAttribute(marker), false);
    assert.equal(changeNotifications, 1);
    assert.deepEqual([...websiteSheet.cssRules].map((rule) => rule.cssText), websiteRules);
});

test("a shadow-root owner stays tracked after its latest write detaches it", async (t) => {
    const window = await page(t);
    const {createInlineStyleLease} = loadRuntime(window);
    const host = window.document.createElement("div");
    const root = host.attachShadow({mode: "open"});
    const target = window.document.createElement("p");
    const nativeSetProperty = nativeDescriptorsByWindow.get(window).setProperty;
    root.append(target);
    window.document.body.append(host);
    const lease = createInlineStyleLease({
        document: window.document,
        isCurrent: () => true,
        outputOwnership: {ownsStyleProperty: (element, name) => element === target && name === "color"},
    });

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
    const nativeSetProperty = nativeDescriptorsByWindow.get(window).setProperty;
    let notification;
    target.addEventListener(changeEvent, (event) => {
        notification = event;
        target.dataset.received = "yes";
    });
    window.document.dispatchEvent(new window.Event(startEvent));

    declaration.setProperty("color", "rgb(9, 8, 7)", "important");

    assert.equal(target.dataset.received, "yes");
    assert.equal(notification.target, target);
    assert.deepEqual({...notification.detail}, {
        action: "setProperty",
        propertyName: "color",
        beforeStyle: null,
        afterStyle: "color: rgb(9, 8, 7) !important;",
    });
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

test("renderer writes are suppressed while website writes remain visible", async (t) => {
    const window = await page(t);
    const target = window.document.getElementById("target");
    const details = [];
    target.addEventListener(changeEvent, (event) => details.push({...event.detail}));
    window.document.dispatchEvent(new window.Event(startEvent));
    window.document.dispatchEvent(new window.Event("website-renderer-output-suspend"));

    const beforeFirstWrite = target.getAttribute("style");
    target.style.setProperty("--darkreader-inline-color", "rgb(100, 110, 120)", "important");
    const afterFirstWrite = target.getAttribute("style");
    window.document.dispatchEvent(new window.Event(outputWriteStartEvent));
    target.style.setProperty("--darkreader-inline-color", "rgb(80, 90, 100)", "important");
    window.document.dispatchEvent(new window.Event(outputWriteStopEvent));
    const beforeColorWrite = target.getAttribute("style");
    target.style.setProperty("color", "rgb(20, 30, 40)", "important");
    const afterColorWrite = target.getAttribute("style");

    assert.deepEqual(details, [
        {action: "setProperty", propertyName: "--darkreader-inline-color", beforeStyle: beforeFirstWrite, afterStyle: afterFirstWrite},
        {action: "setProperty", propertyName: "color", beforeStyle: beforeColorWrite, afterStyle: afterColorWrite},
    ]);
    window.document.dispatchEvent(new window.Event("website-renderer-output-resume"));
    window.document.dispatchEvent(new window.Event(outputWriteStartEvent));
    target.style.setProperty("--darkreader-inline-color", "rgb(80, 90, 100)", "important");
    window.document.dispatchEvent(new window.Event(outputWriteStopEvent));
    assert.equal(details.length, 2);
    window.document.dispatchEvent(new window.Event(stopEvent));
});

test("direct property setters and cssText replacement send declaration hints", async (t) => {
    const window = await page(t);
    const target = window.document.getElementById("target");
    const setterValues = new WeakMap();
    window.document.dispatchEvent(new window.Event(stopEvent));
    Object.defineProperty(window.CSSStyleDeclaration.prototype, "cssFloat", {
        configurable: true,
        set(value) { setterValues.set(this, value); },
    });
    await installBridgeScript();
    const details = [];
    target.addEventListener(changeEvent, (event) => details.push({...event.detail}));
    const beforeFloatWrite = target.getAttribute("style");
    target.style.cssFloat = "left";
    const afterFloatWrite = target.getAttribute("style");
    target.style.cssText = "color: rgb(4, 5, 6) !important";
    const afterCssTextWrite = target.getAttribute("style");

    assert.deepEqual(details, [
        {action: "property", propertyName: "float", beforeStyle: beforeFloatWrite, afterStyle: afterFloatWrite},
        {action: "property", propertyName: null, beforeStyle: afterFloatWrite, afterStyle: afterCssTextWrite},
    ]);
    assert.equal(setterValues.get(target.style), "left");
    window.document.dispatchEvent(new window.Event(stopEvent));
});

test("style attribute wrappers coerce each name only once", async (t) => {
    const window = await page(t);
    const target = window.document.getElementById("target");
    const details = [];
    target.addEventListener(changeEvent, (event) => details.push({...event.detail}));
    window.document.dispatchEvent(new window.Event(startEvent));

    function changingName() {
        let conversions = 0;
        return {
            [Symbol.toPrimitive]() {
                conversions += 1;
                return conversions === 1 ? "style" : "class";
            },
            conversions: () => conversions,
        };
    }

    const setName = changingName();
    const beforeSet = target.getAttribute("style");
    target.setAttribute(setName, "color: red");
    assert.equal(setName.conversions(), 1);
    const afterSet = target.getAttribute("style");
    assert.equal(afterSet, "color: red");
    assert.deepEqual(details, [{action: "setAttribute", propertyName: null, beforeStyle: beforeSet, afterStyle: afterSet}]);

    const removeName = changingName();
    target.removeAttribute(removeName);
    assert.equal(removeName.conversions(), 1);
    assert.equal(target.hasAttribute("style"), false);
    assert.deepEqual(details, [
        {action: "setAttribute", propertyName: null, beforeStyle: beforeSet, afterStyle: afterSet},
        {action: "removeAttribute", propertyName: null, beforeStyle: afterSet, afterStyle: null},
    ]);
    assert.throws(() => target.setAttribute(Symbol("style"), "color: blue"), (error) => error.name === "TypeError");

    const invalidReceiverName = changingName();
    assert.throws(
        () => Reflect.apply(target.setAttribute, {}, [invalidReceiverName, "color: blue"]),
        (error) => error.name === "TypeError",
    );
    assert.equal(invalidReceiverName.conversions(), 0);
});

test("toggleAttribute style changes notify about replacement and removal", async (t) => {
    const window = await page(t);
    const target = window.document.getElementById("target");
    const details = [];
    target.setAttribute("style", "color: red");
    target.addEventListener(changeEvent, (event) => details.push({...event.detail}));
    window.document.dispatchEvent(new window.Event(startEvent));

    const beforeRemove = target.getAttribute("style");
    target.toggleAttribute("style");
    assert.equal(target.hasAttribute("style"), false);
    target.toggleAttribute("style", true);
    assert.equal(target.getAttribute("style"), "");
    assert.deepEqual(details, [
        {action: "toggleAttribute", propertyName: null, beforeStyle: beforeRemove, afterStyle: null},
        {action: "toggleAttribute", propertyName: null, beforeStyle: null, afterStyle: ""},
    ]);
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

test("style attribute replacement restores the latest owned property and keeps unrelated declarations", async (t) => {
    const window = await page(t);
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const ownership = {
        ownsStyleProperty: (element, name) => element === target && name === "color",
    };
    window.document.dispatchEvent(new window.Event(startEvent));
    const lease = createInlineStyleLease({document: window.document, isCurrent: () => true, outputOwnership: ownership});

    target.setAttribute("style", "color: rgb(1, 2, 3) !important; background-color: red");
    target.setAttribute("style", "color: rgb(40, 50, 60) !important; background-color: blue");
    window.document.dispatchEvent(new window.Event(outputWriteStartEvent));
    target.style.removeProperty("color");
    window.document.dispatchEvent(new window.Event(outputWriteStopEvent));
    lease.restoreLatest();

    assert.equal(target.style.getPropertyValue("color"), "rgb(40, 50, 60)");
    assert.equal(target.style.getPropertyPriority("color"), "important");
    assert.equal(target.style.getPropertyValue("background-color"), "blue");
    lease.dispose();
});

test("style attribute removal stays removed without reverting later unrelated state", async (t) => {
    const window = await page(t);
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const ownership = {
        ownsStyleProperty: (element, name) => element === target && name === "color",
    };
    window.document.dispatchEvent(new window.Event(startEvent));
    const lease = createInlineStyleLease({document: window.document, isCurrent: () => true, outputOwnership: ownership});

    target.setAttribute("style", "color: rgb(1, 2, 3) !important");
    target.removeAttribute("style");
    target.style.setProperty("width", "12px");
    window.document.dispatchEvent(new window.Event(outputWriteStartEvent));
    target.style.setProperty("color", "rgb(1, 2, 3)");
    window.document.dispatchEvent(new window.Event(outputWriteStopEvent));
    lease.restoreLatest();

    assert.equal(target.style.getPropertyValue("color"), "");
    assert.equal(target.style.getPropertyValue("width"), "12px");
    assert.equal(target.hasAttribute("style"), true);
    lease.dispose();
});

test("a website-created empty style attribute survives renderer cleanup", async (t) => {
    const window = await page(t);
    const {createInlineStyleLease} = loadRuntime(window);
    const target = window.document.getElementById("target");
    const ownership = {
        ownsStyleProperty: (element, name) => element === target && name === "color",
    };
    window.document.dispatchEvent(new window.Event(startEvent));
    const lease = createInlineStyleLease({document: window.document, isCurrent: () => true, outputOwnership: ownership});

    target.dispatchEvent(new window.CustomEvent(changeEvent, {
        bubbles: true,
        composed: true,
        detail: {action: "setProperty", propertyName: "color", beforeStyle: null, afterStyle: null},
    }));
    window.document.dispatchEvent(new window.Event(outputWriteStartEvent));
    target.style.setProperty("color", "rgb(1, 2, 3)");
    window.document.dispatchEvent(new window.Event(outputWriteStopEvent));
    target.setAttribute("style", "");
    window.document.dispatchEvent(new window.Event(outputWriteStartEvent));
    target.style.removeProperty("color");
    window.document.dispatchEvent(new window.Event(outputWriteStopEvent));
    lease.restoreLatest();

    assert.equal(target.style.length, 0);
    assert.equal(target.hasAttribute("style"), true);
    assert.equal(target.getAttribute("style"), "");
    lease.dispose();
});
