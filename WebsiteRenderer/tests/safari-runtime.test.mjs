import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import test from "node:test";
import {JSDOM} from "jsdom";
import {loadRuntime} from "./runtime-helpers.mjs";
import {channel, routeDocuments} from "../../SafariWebExtension/Resources/src/browser-authority.ts";
import {classifyNativeAppearance, NativeAppearanceMonitor} from "../../SafariWebExtension/Resources/src/shared/native-appearance-monitor.ts";
const rendererPath = process.env.RENDERER_UNDER_TEST ?? new URL("../.build/vendor/darkreader.js", import.meta.url);
const darkReaderBundle = await readFile(rendererPath, "utf8");
import {installContent} from "../../SafariWebExtension/Resources/src/content.ts";
import "../../SafariWebExtension/Resources/Generated/resolver.js";

function signal() {
    const listeners = [];
    return {
        addListener(listener) { listeners.push(listener); },
        emit(...args) { for (const listener of listeners) listener(...args); },
    };
}
const settle = () => new Promise(resolve => setImmediate(resolve));
const topID = "CF3DC88B-412E-4ADE-8E37-D3571BFE527A";
const replacementID = "01d90ce1-385c-4ee5-89a1-aadc8aea69e4";

async function setup(t, overrides = {}) {
    const url = "https://example.com/docs";
    const {window} = new JSDOM(overrides.body ?? "<!doctype html><p>website</p>", {
        url, pretendToBeVisual:true,
        runScripts:overrides.actualRenderer || overrides.loadRendererBundle ? "outside-only" : undefined,
    });
    if (overrides.actualRenderer || overrides.loadRendererBundle) {
        window.SVGStyleElement ??= class extends window.SVGElement {};
        window.SVGTextElement ??= class extends window.SVGElement {};
        window.eval(darkReaderBundle);
    }
    await settle();
    if (overrides.traceMutations) {
        const NativeObserver = window.MutationObserver;
        window.MutationObserver = class extends NativeObserver {
            constructor(callback) {
                let observer;
                super(records => {
                    if (observer?.appearanceObserver) overrides.trace.push({phase:"appearance-delivered",
                        records:describe(records)});
                    callback(records);
                });
                observer = this;
            }
            observe(target, options) {
                this.appearanceObserver = options.attributeFilter?.includes("data-theme") === true;
                super.observe(target, options);
            }
            takeRecords() {
                if (overrides.omitDrain?.value && this.appearanceObserver) {
                    overrides.trace.push({phase:"appearance-drain-bypassed"});
                    return [];
                }
                const records = super.takeRecords();
                if (this.appearanceObserver) overrides.trace.push({phase:records.length ? "appearance-drained" : "appearance-empty-drain",
                    records:describe(records)});
                return records;
            }
        };
        function describe(records) {
            return records.map(record => ({type:record.type, attribute:record.attributeName, old:record.oldValue,
                current:record.type === "attributes" ? record.target.getAttribute(record.attributeName) : undefined,
                target:record.target.localName ?? record.target.nodeName,
                added:[...record.addedNodes].map(node => ({name:node.localName ?? node.nodeName,
                    owned:window.DarkReader?.outputOwnership?.isOwnedNode(node)})),
                removed:[...record.removedNodes].map(node => ({name:node.localName ?? node.nodeName,
                    owned:window.DarkReader?.outputOwnership?.isOwnedNode(node)}))}));
        }
        for (const name of ["website-renderer-output-suspend", "website-renderer-output-resume",
            "website-renderer-inline-style-change", "website-renderer-stylesheet-replaced"]) {
            window.document.addEventListener(name, () => overrides.trace.push({phase:"event", name}), true);
        }
    }
    if (overrides.scheme) window.document.documentElement.style.colorScheme = overrides.scheme;
    if (overrides.omitDataThemeObservation) {
        const MutationObserver = window.MutationObserver;
        window.MutationObserver = class extends MutationObserver {
            observe(target, options) {
                super.observe(target, {
                    ...options,
                    attributeFilter: options.attributeFilter.filter(name => name !== "data-theme"),
                });
            }
        };
    }
    window.matchMedia = () => ({matches:true, addEventListener() {}, removeEventListener() {}});
    const tab = {id:1, windowId:2, active:true, incognito:false, url};
    const state = {messages:[],reads:0, enabled:false, access:true, granted:true, paused:false, link:"#f00", ...overrides};
    const browser = {
        runtime:{
            id:"extension", onConnect:signal(),
            async sendNativeMessage(_, {requestID, operation, scopes}) {
                state.reads++;
                state.lastPage = scopes.at(-1);
                const rows = [{kind:"global"},{kind:"device"},...scopes].map(scope => {
                    if (scope.kind === "global") return {scope,state:"present",incarnation:"global",fields:{link:state.link}};
                    if (scope.kind === "device") return {scope,state:"present",incarnation:"device",fields:{paused:state.paused}};
                    if (scope.kind === "host") return {scope,state:"present",incarnation:"60000000-0000-4000-8000-000000000007",fields:{activation:"on",useMyTheme:!state.scheme}};
                    return {scope,state:"absent"};
                });
                const projection = {revision:state.reads, scopes:rows, themes:[],paused:state.paused};
                if (state.wait) await state.wait;
                return {version:1,requestID,operation,status:"success",projection};
            },
        },
        tabs:{get:async()=>tab,onUpdated:signal(),onActivated:signal(),onRemoved:signal()},
        windows:{onFocusChanged:signal()},
        permissions:{contains:async()=>state.granted,onRemoved:signal(),onAdded:signal()},
    };
    const access = async () => state.access ? {status:"valid",evidence:{validity:state.validity ?? {kind:"nonExpiring"}}} : {status:"unknown"};
    routeDocuments(browser, globalThis.PreferenceResolver.evaluate, access);
    const connect = () => {
        const incoming = signal();
        const outgoing = signal();
        const onDisconnect = signal();
        let closed = false;
        const disconnect = () => {
            if (closed) return;
            closed = true;
            onDisconnect.emit();
        };
        const sender = {id:"extension",tab:{...tab},frameId:0,documentId:topID,url:window.location.href,...state.sender};
        const port = {name:channel,sender,onMessage:outgoing,onDisconnect,disconnect,postMessage(message) {
            state.messages.push(message);
            incoming.emit(message);
        }};
        state.port = port;
        globalThis.queueMicrotask(()=>browser.runtime.onConnect.emit(port));
        return {name:channel,onMessage:incoming,onDisconnect,disconnect,postMessage:outgoing.emit};
    };
    const testRenderer = {
        enable(_theme,fixes) {state.enabled = true; state.css = fixes.css;},
        disable() {state.enabled = false;}, auto() {},
    };
    const maintained = loadRuntime(window);
    const close = installContent(window,connect,{
        createAppearanceEffect:options=>{
            const effect = maintained.createAppearanceEffect({
                ...options, renderer:overrides.actualRenderer ? window.DarkReader : testRenderer,
            });
            if (overrides.actualRenderer && overrides.observeSuspension) {
                const suspend = effect.withOutputSuspended.bind(effect);
                effect.withOutputSuspended = read => overrides.observeSuspension(effect, suspend, read, options.document);
            }
            return effect;
        },
    }, overrides.actualRenderer ? window.DarkReader.outputOwnership : {isOwnedNode:()=>false});
    t.after(()=>{close(); window.close();});
    await settle();
    return {browser,state,window,tab,activate:()=>browser.tabs.onActivated.emit({tabId:1,windowId:tab.windowId})};
}

test("visible page stays stale until lifecycle return, coalesces triggers and restores on pause", async t => {
    const {browser,state,activate,window} = await setup(t);
    assert.equal(state.enabled,true);
    assert.match(state.css,/#f00/);
    state.link = "#00f";
    t.mock.timers.enable({apis:["setTimeout","setInterval"]});
    t.mock.timers.tick(60_000);
    await settle();
    assert.equal(state.reads,1);
    browser.windows.onFocusChanged.emit(-1);
    browser.windows.onFocusChanged.emit(2);
    activate();
    await settle();
    assert.equal(state.reads,2);
    assert.match(state.css,/#00f/);
    state.paused = true;
    window.dispatchEvent(new window.PageTransitionEvent("pageshow",{persisted:true}));
    await settle();
    assert.equal(state.enabled,false);
    state.paused = false;
    window.dispatchEvent(new window.Event("pagehide"));
    window.dispatchEvent(new window.PageTransitionEvent("pageshow",{persisted:true}));
    await settle();
    assert.equal(state.enabled,true);
});

test("superseded reads and explicit grant loss cannot apply an old decision", async t => {
    const old = Promise.withResolvers();
    const {browser,state,activate} = await setup(t,{wait:old.promise});
    state.wait = undefined;
    state.link = "#abc";
    activate();
    await settle();
    assert.equal(state.reads,2);
    assert.match(state.css,/#abc/);
    old.resolve();
    await settle();
    assert.match(state.css,/#abc/);
    browser.permissions.onRemoved.emit();
    assert.equal(state.enabled,false);
    state.granted = false;
    activate();
    await settle();
    assert.equal(state.reads,2);
    state.granted = true;
    state.access = false;
    activate();
    await settle();
    assert.equal(state.enabled,false);
    assert.equal(state.reads,2);
});

test("wrong extension, missing privacy and incorrect top URL never read preferences", async t => {
    for (const sender of [{id:"other"},{tab:{id:1}},{url:"https://other.example/"},{frameId:1}]) {
        const {state} = await setup(t,{sender});
        assert.equal(state.reads,0);
        assert.equal(state.enabled,false);
    }
});

test("a lost port stays disconnected until lifecycle demand and rejects a late response", async t => {
    const old = Promise.withResolvers();
    const {window,state} = await setup(t,{wait:old.promise});
    state.port.disconnect();
    old.resolve();
    await settle();
    assert.equal(state.enabled,false);
    assert.equal(state.reads,1);
    window.dispatchEvent(new window.PageTransitionEvent("pageshow",{persisted:true}));
    await settle();
    assert.equal(state.reads,2);
    assert.equal(state.enabled,true);
});

test("finite access expires locally without any preference read", async t => {
    t.mock.timers.enable({apis:["Date","setTimeout"],now:1000});
    const {state} = await setup(t,{validity:{kind:"finite",validUntil:1100}});
    assert.equal(state.enabled,true);
    t.mock.timers.tick(101);
    assert.equal(state.enabled,false);
    assert.equal(state.reads,1);
});

test("revocation cancels a queued activation and retires a pending native response", async t => {
    const {browser,state,activate} = await setup(t);
    activate();
    browser.permissions.onRemoved.emit();
    await settle();
    assert.equal(state.reads,1);
    assert.equal(state.enabled,false);
    const delayed = Promise.withResolvers();
    state.wait = delayed.promise;
    browser.permissions.onAdded.emit();
    await settle();
    assert.equal(state.reads,2);
    browser.permissions.onRemoved.emit();
    delayed.resolve();
    await settle();
    assert.equal(state.enabled,false);
});

test("resume checks absolute validity even when the deadline callback was suspended", async t => {
    t.mock.timers.enable({apis:["Date","setTimeout"],now:1000});
    const {window,state} = await setup(t,{validity:{kind:"finite",validUntil:1100}});
    assert.equal(state.enabled,true);
    t.mock.timers.setTime(1200);
    window.dispatchEvent(new window.PageTransitionEvent("pageshow",{persisted:true}));
    assert.equal(state.enabled,false);
    await settle();
    assert.equal(state.reads,1);
});

test("a changed document location cannot accept a pending delivery", async t => {
    const delayed = Promise.withResolvers();
    const {window,state} = await setup(t,{wait:delayed.promise});
    window.history.pushState(null,"","/other");
    delayed.resolve();
    await settle();
    assert.equal(state.enabled,false);
});

test("a child cannot cross the private partition or assume a different top document", async t => {
    const {browser,state} = await setup(t);
    let rejected = 0;
    for (const tab of [{incognito:true},{url:"https://other.example/"}]) {
        browser.runtime.onConnect.emit({
            ...state.port,
            sender:{...state.port.sender,frameId:1,documentId:replacementID,tab:{...state.port.sender.tab,...tab}},
            disconnect:()=>{rejected++;},
        });
    }
    assert.equal(rejected,2);
    assert.equal(state.reads,1);
    assert.equal(state.enabled,true);
});

test("native appearance observation filters renderer style writes and keeps mixed site edits", async t => {
    const {window} = new JSDOM("<!doctype html><p>site</p>", {pretendToBeVisual:true});
    t.after(() => window.close());
    const root = window.document.documentElement;
    root.style.setProperty("--renderer-output", "dark");
    function monitorEnvironmentRead(readWebsite) {
        const output = root.style.getPropertyValue("--renderer-output");
        root.style.removeProperty("--renderer-output");
        try {
            return readWebsite();
        } finally {
            root.style.setProperty("--renderer-output", output);
        }
    }
    const monitor = new NativeAppearanceMonitor(window.document, {
        outputOwnership: {
            isOwnedNode: () => false,
        },
        withOutputSuspended: monitorEnvironmentRead,
    });
    const controller = new window.AbortController();
    let notifications = 0;
    let unsampledNotifications = 0;
    monitor.observe(() => notifications++, controller.signal);
    const unsampledMonitor = new NativeAppearanceMonitor(window.document, {
        outputOwnership: {isOwnedNode: () => false},
        withOutputSuspended: monitorEnvironmentRead,
    });
    const unownedController = new window.AbortController();
    unsampledMonitor.observe(() => unsampledNotifications++, unownedController.signal);

    monitor.current();
    await settle();
    assert.equal(notifications, 0, "a sampled renderer output write does not request another refresh");
    assert.equal(unsampledNotifications, 1, "an unsampled observer reports the same renderer output write");

    root.style.setProperty("color", "red");
    monitor.current();
    await settle();
    assert.equal(notifications, 1, "a site style edit remains observable alongside renderer output writes");

    root.setAttribute("style", "--renderer-output: dark; color: blue");
    root.style.setProperty("--renderer-output", "light");
    await settle();
    assert.equal(notifications, 2, "batched mixed style records preserve the site change");
    controller.abort();
    unownedController.abort();
});

test("renderer style text filtering preserves site and mixed child-list mutations", async t => {
    const {window} = new JSDOM("<!doctype html><head></head><body></body>", {pretendToBeVisual:true});
    t.after(() => window.close());
    const rendererStyle = window.document.createElement("style");
    const siteStyle = window.document.createElement("style");
    window.document.head.append(rendererStyle, siteStyle);
    const monitor = new NativeAppearanceMonitor(window.document, {
        outputOwnership: {isOwnedNode:node => node === rendererStyle},
        withOutputSuspended:read => read(),
    });
    const controller = new window.AbortController();
    let notifications = 0;
    monitor.observe(() => notifications++, controller.signal);

    rendererStyle.append(window.document.createTextNode("renderer output"));
    await settle();
    assert.equal(notifications, 0, "text-only renderer style writes do not request another sample");

    siteStyle.append(window.document.createTextNode("site stylesheet"));
    await settle();
    assert.equal(notifications, 1, "site-owned stylesheet text remains observable");

    const siteNode = window.document.createElement("span");
    rendererStyle.append(window.document.createTextNode("renderer output"), siteNode);
    siteNode.remove();
    await settle();
    assert.equal(notifications, 2, "a mixed renderer-style mutation keeps its unowned element change");
    controller.abort();
});

test("data-theme mutation leaves native dark and activates the renderer when the site becomes light", async t => {
    for (const omitDataThemeObservation of [false, true]) {
        const {state, window} = await setup(t, {scheme:"dark", omitDataThemeObservation, loadRendererBundle:true});
        const root = window.document.documentElement;
        root.setAttribute("data-theme", "dark");
        const getComputedStyle = window.getComputedStyle.bind(window);
        window.getComputedStyle = (element, pseudoElement) => {
            const style = getComputedStyle(element, pseudoElement);
            if (element !== root && element !== window.document.body) return style;
            return new Proxy(style, {
                get(target, property) {
                    if (property === "colorScheme") {
                        return element === root ? root.getAttribute("data-theme") ?? "light" : "normal";
                    }
                    return Reflect.get(target, property, target);
                },
            });
        };
        assert.equal(state.enabled, false);
        assert.equal(classifyNativeAppearance(window.document), "dark");
        assert.equal(state.reads, 1);

        root.setAttribute("data-theme", "light");
        await settle();
        await settle();
        assert.equal(classifyNativeAppearance(window.document), "light");
        assert.equal(state.reads, 1, "the observer reevaluates native appearance without a preference read");
        assert.equal(state.enabled, omitDataThemeObservation ? false : true);
    }
});

test("native samples preserve root and nested inline variables through renderer lifetimes", async t => {
    for (const omitDrain of [false, true]) {
        const trace = [];
        const suspension = {count:0, overflow:false};
        const drain = {value:false};
        const {browser, state, window} = await setup(t, {actualRenderer:true, scheme:"light", traceMutations:true, trace,
            omitDrain:drain, body:"<!doctype html><html style=\"--site-background: #fff; --site-color: #fff\"><head>" +
                "<style>body { background-color: var(--site-background); } p { color: var(--site-color); }</style>" +
                "</head><body><p style=\"color: var(--site-color) !important\">website</p></body></html>",
            observeSuspension:(_effect, suspend, read, document) => {
                suspension.count++;
                if (suspension.count > 12) {
                    suspension.overflow = true;
                    return false;
                }
                const target = document.querySelector("p");
                const before = {value:target.style.getPropertyValue("color"), priority:target.style.getPropertyPriority("color")};
                let during;
                const result = suspend(() => {
                    target.style.setProperty("color", before.value, before.priority);
                    target.style.setProperty("color", "rgb(1, 2, 3)", before.priority);
                    target.style.setProperty("color", before.value, before.priority);
                    during = target.getAttribute("style");
                    return read();
                });
                const after = {value:target.style.getPropertyValue("color"), priority:target.style.getPropertyPriority("color")};
                trace.push({phase:"sample", before, during, after});
                return result;
            },
        });
        const target = window.document.querySelector("p");
        const root = window.document.documentElement;
        const authoredValue = "var(--site-color)";
        assert.equal(target.style.getPropertyValue("color"), authoredValue);
        assert.equal(target.style.getPropertyPriority("color"), "important");
        assert.equal(root.style.getPropertyValue("--site-background"), "#fff");
        assert.equal(root.style.getPropertyValue("--site-color"), "#fff");
        const rootOutput = [...window.document.querySelectorAll("style.darkreader")].map(style => style.textContent).join("\n");
        assert.match(rootOutput, /--darkreader-neutral-background/);
        assert.equal(state.reads, 1);
        assert.ok(trace.some(entry => entry.phase === "sample" && entry.before.value === authoredValue &&
            entry.before.priority === "important" && entry.during.includes(authoredValue) &&
            entry.after.value === authoredValue && entry.after.priority === "important"),
            "same-value and transient author writes remain intact during a native sample");

        suspension.count = 0;
        drain.value = omitDrain;
        window.document.documentElement.classList.add("sample-trigger");
        await settle();
        await settle();
        if (omitDrain) {
            assert.ok(suspension.overflow, "bypassing only the appearance observer drain reproduces the bounded refresh loop");
            assert.equal(suspension.count, 13);
        } else {
            assert.ok(suspension.count > 0 && suspension.count <= 2,
                `native appearance output settles after a bounded number of samples (got ${suspension.count})`);
            assert.equal(window.DarkReader.isEnabled(), true);
        }
        const editedValue = "rgb(210, 220, 230)";
        target.style.setProperty("color", editedValue, "important");
        await settle();
        assert.equal(target.style.getPropertyValue("color"), editedValue);
        assert.equal(target.style.getPropertyPriority("color"), "important");
        browser.permissions.onRemoved.emit();
        assert.equal(window.DarkReader.isEnabled(), false);
        assert.equal(target.style.getPropertyValue("color"), editedValue);
        assert.equal(target.style.getPropertyPriority("color"), "important");
        assert.equal(root.style.getPropertyValue("--site-background"), "#fff");
        assert.equal(root.style.getPropertyValue("--site-color"), "#fff");
        assert.equal(state.reads, 1, "page mutation reevaluation does not reread native preferences");
    }
});

test("ordinary activation preserves native dark pages and restores a light page on grant loss", async t => {
    const dark = await setup(t,{scheme:"dark"});
    assert.equal(dark.state.enabled,false);
    const light = await setup(t,{scheme:"light"});
    assert.equal(light.state.enabled,true);
    light.browser.permissions.onRemoved.emit();
    assert.equal(light.state.enabled,false);
});

function connectFrame(browser,state,sender) {
    const port = {name:channel,sender:{...state.port.sender,...sender},messages:[],closed:false,
        onMessage:signal(),onDisconnect:signal(),
        postMessage(message) { this.messages.push(message); },
        disconnect() { this.closed = true; this.onDisconnect.emit(); },
    };
    browser.runtime.onConnect.emit(port);
    return port;
}

test("a same-URL replacement binds the new Safari document and ignores the old port", async t => {
    const {browser,state} = await setup(t);
    const old = state.port;
    const first = state.messages.find(message=>message.type === "start").binding;
    assert.equal(first.recipient.document,topID);
    const {messages:decisions} = connectFrame(browser,state,{documentId:replacementID});
    assert.equal(state.enabled,false);
    await settle();
    const start = decisions.find(message=>message.type === "start");
    assert.equal(start.binding.recipient.frame,0);
    assert.equal(start.binding.recipient.document,replacementID);
    assert.equal(start.binding.topDocument,replacementID);
    assert.notEqual(start.binding.recipient.connection,first.recipient.connection);
    assert.equal(decisions.at(-1).type,"decision");
    old.onMessage.emit({type:"refresh"});
    await settle();
    assert.equal(state.reads,2);
});

test("missing or malformed browser identity cannot start a receiver", async t => {
    for (const documentId of [undefined,null,7,""," ","invalid",topID+" ","00000000-0000-0000-0000-000000000000"]) {
        const {state} = await setup(t,{sender:{documentId}});
        assert.deepEqual(state.messages,[]);
        assert.equal(state.reads,0);
        assert.equal(state.enabled,false);
    }
});

test("a top replacement without an ID immediately restores the active page", async t => {
    const {browser,state} = await setup(t);
    assert.equal(state.enabled,true);
    const rejected = connectFrame(browser,state,{documentId:undefined});
    assert.equal(rejected.closed,true);
    assert.equal(state.enabled,false);
    const replacement = connectFrame(browser,state,{documentId:replacementID});
    await settle();
    assert.equal(replacement.messages.at(-1).type,"decision");
    assert.equal(state.reads,2);
});

test("a missing or contested top identity retires its page and blocks late replies", async t => {
    for (const documentId of [undefined,topID.toLowerCase()]) {
        const {browser,state} = await setup(t);
        const pending = Promise.withResolvers();
        state.wait = pending.promise;
        const child = connectFrame(browser,state,{frameId:1,documentId:replacementID});
        await settle();
        assert.equal(state.reads,2);
        const rejected = connectFrame(browser,state,{documentId});
        assert.equal(rejected.closed,true);
        assert.equal(child.closed,true);
        pending.resolve();
        state.port.onMessage.emit({type:"refresh"});
        await settle();
        assert.equal(state.enabled,false);
        assert.equal(state.reads,2);
        assert.deepEqual(rejected.messages,[]);
        assert.equal(state.messages.filter(m=>m.type === "decision").length,1);
        assert.equal(child.messages.some(m=>m.type === "start"),false);
    }
});

test("a rejected child replacement detaches only that frame and fences its pending grant", async t => {
    const {browser,state} = await setup(t);
    const child = connectFrame(browser,state,{frameId:1,documentId:replacementID});
    await settle();
    const decision = child.messages.at(-1);
    assert.equal(decision.type,"decision");
    const pending = Promise.withResolvers();
    browser.permissions.contains = () => pending.promise;
    child.onMessage.emit({type:"resource",key:1,generation:decision.generation,url:"https://example.com/image"});
    for (const documentId of [undefined,topID]) {
        const rejected = connectFrame(browser,state,{frameId:1,documentId});
        assert.equal(rejected.closed,true);
        assert.deepEqual(rejected.messages,[]);
    }
    assert.equal(child.closed,true);
    pending.resolve(true);
    child.onMessage.emit({type:"refresh"});
    await settle();
    assert.equal(child.messages.at(-1),decision);
    assert.equal(state.enabled,true);
    assert.equal(state.reads,2);
});

test("foreign senders and conflicting tab or profile identities cannot displace the current page", async t => {
    const {browser,state,tab} = await setup(t);
    for (const sender of [{id:"other",documentId:undefined},{url:"https://other.example/",documentId:undefined},
        {tab:{...tab,incognito:true},documentId:replacementID},{tab:{...tab,id:2}},{tab:{...tab,id:3,incognito:true}}]) {
        const rejected = connectFrame(browser,state,sender);
        assert.equal(rejected.closed,true);
        assert.deepEqual(rejected.messages,[]);
    }
    await settle();
    assert.equal(state.enabled,true);
    assert.equal(state.reads,1);
});

test("an inaccessible child cannot consume a granted parent's appearance", async t => {
    const {browser,state} = await setup(t);
    const messages = [];
    browser.permissions.contains = async ({origins}) => origins[0] === "https://example.com/*";
    browser.runtime.onConnect.emit({...state.port,
        sender:{...state.port.sender,frameId:2,documentId:replacementID,url:"https://elsewhere.example/"},
        onMessage:signal(),onDisconnect:signal(),disconnect() {},postMessage:message=>messages.push(message)});
    await settle();
    assert.equal(messages.some(message=>message.type === "decision"),false);
    assert.equal(state.enabled,true);
});

function connectChild(browser, state) {
    state.childNumber = (state.childNumber ?? 0) + 1;
    const documentId = `75f9d8d1-ad0e-44bb-a18f-${String(state.childNumber).padStart(12,"0")}`;
    return connectFrame(browser,state,{frameId:3,documentId,url:"https://child.example/"}).messages;
}

test("only independently granted frames receive a top-document binding", async t => {
    const {browser,state} = await setup(t);
    for (const answer of [false, undefined, new Error("unavailable")]) {
        browser.permissions.contains = async ({origins}) => {
            if (origins[0] === "https://example.com/*") return true;
            if (answer instanceof Error) throw answer;
            return answer;
        };
        const messages = connectChild(browser,state);
        await settle();
        assert.ok(messages.length > 0);
        for (const message of messages) assert.deepEqual(message,{type:"invalidate"});
        assert.equal(state.enabled,true);
    }
    browser.permissions.contains = async () => true;
    const granted = connectChild(browser,state);
    await settle();
    const binding = granted.find(m=>m.type === "start").binding;
    assert.equal(binding.topLevelURL,"https://example.com/docs");
    assert.equal(binding.recipient.frame,3);
    assert.equal(granted.at(-1).type,"decision");
    granted.length = 0;
    browser.permissions.onRemoved.emit();
    assert.deepEqual(granted,[{type:"invalidate"}]);
    browser.permissions.contains = async ({origins}) => origins[0] !== "https://example.com/*";
    browser.permissions.onAdded.emit();
    await settle();
    for (const message of granted) assert.deepEqual(message,{type:"invalidate"});
});

test("revocation while checking a child prevents late binding and preference disclosure", async t => {
    const {browser,state} = await setup(t);
    const pending = Promise.withResolvers();
    browser.permissions.contains = async ({origins}) => origins[0] === "https://example.com/*" || pending.promise;
    const messages = connectChild(browser,state);
    await settle();
    browser.permissions.onRemoved.emit();
    pending.resolve(true);
    await settle();
    assert.equal(state.enabled,false);
    for (const message of messages) assert.deepEqual(message,{type:"invalidate"});
});

for (const first of ["browser","content","browser only"]) {
    test("SPA navigation revalidates once without a reload, " + first + " first", async t => {
        const {browser,state,tab,window} = await setup(t);
        state.link = "#abc";
        window.history.pushState(null,"","/next");
        function browserEvent() {
            tab.url = window.location.href;
            browser.tabs.onUpdated.emit(1,{url:tab.url});
        }
        function contentEvent() { window.dispatchEvent(new window.Event("popstate")); }
        if (first === "content") contentEvent();
        else browserEvent();
        await settle();
        if (first === "content") {
            assert.equal(state.enabled,false);
            assert.equal(state.reads,1);
            browserEvent();
        } else if (first === "browser") contentEvent();
        await settle();
        assert.equal(state.enabled,true);
        assert.equal(state.reads,2);
        assert.equal(state.lastPage.path,"/next");
        assert.match(state.css,/#abc/);
    });
}

test("a document location hint cannot select a website without browser confirmation", async t => {
    const {browser,tab,state,window} = await setup(t);
    window.history.pushState(null,"","/next#anchor");
    window.dispatchEvent(new window.Event("hashchange"));
    await settle();
    assert.equal(state.enabled,false);
    assert.equal(state.reads,1);
    tab.url = "https://example.com/disagreement";
    browser.tabs.onUpdated.emit(1,{url:tab.url});
    await settle();
    assert.equal(state.enabled,false);
    assert.equal(state.reads,1);
    tab.url = window.location.href;
    browser.tabs.onUpdated.emit(1,{url:tab.url});
    await settle();
    assert.equal(state.reads,2);
    assert.equal(state.lastPage.path,"/next");
    assert.equal(state.enabled,true);
});

test("browser navigation retires a pending read before evaluating the replacement page", async t => {
    const old = Promise.withResolvers();
    const {browser,tab,state,window} = await setup(t,{wait:old.promise});
    state.wait = undefined;
    state.link = "#abc";
    window.history.replaceState(null,"","/new");
    tab.url = window.location.href;
    browser.tabs.onUpdated.emit(1,{url:tab.url});
    await settle();
    assert.equal(state.reads,2);
    assert.equal(state.lastPage.path,"/new");
    assert.match(state.css,/#abc/);
    old.resolve();
    await settle();
    assert.match(state.css,/#abc/);
    assert.equal(state.reads,2);
});

test("top grant is checked again before disclosing a binding to an independently allowed child", async t => {
    const {browser,state} = await setup(t);
    const pending = Promise.withResolvers();
    let topGranted = true;
    browser.permissions.contains = async ({origins}) => origins[0] === "https://example.com/*" ? topGranted : pending.promise;
    const messages = connectChild(browser,state);
    await settle();
    topGranted = false;
    pending.resolve(true);
    await settle();
    for (const message of messages) assert.deepEqual(message,{type:"invalidate"});
    assert.equal(state.enabled,false);
});

test("a missing top grant never releases even the initial document binding", async t => {
    for (const granted of [false,undefined]) {
        const {state} = await setup(t,{granted});
        assert.equal(state.reads,0);
        assert.ok(state.messages.length);
        for (const message of state.messages) assert.deepEqual(message,{type:"invalidate"});
    }
});

test("a browser URL change waits for the document to observe the same address", async t => {
    const {browser,state,window,tab} = await setup(t);
    tab.url = "https://example.com/later";
    browser.tabs.onUpdated.emit(1,{url:tab.url});
    assert.equal(state.enabled,false);
    await settle();
    assert.equal(state.reads,1);
    window.history.replaceState(null,"","/later");
    window.dispatchEvent(new window.Event("popstate"));
    window.dispatchEvent(new window.Event("hashchange"));
    await settle();
    assert.equal(state.lastPage.path,"/later");
    assert.equal(state.reads,2);
    assert.equal(state.enabled,true);
});

for (const source of ["browser", "content"]) {
    for (const first of ["B", "A"]) {
        test(`SPA A → B → A via ${source} reconfirms A once when ${first} settles first`, async t => {
            const {browser, state, window, tab} = await setup(t);
            const original = {...tab};
            const pendingB = Promise.withResolvers();
            const returningA = Promise.withResolvers();
            const lookups = [pendingB, returningA];
            browser.tabs.get = async () => lookups.shift()?.promise ?? {...tab};
            const navigate = address => {
                window.history.replaceState(null, "", address);
                tab.url = window.location.href;
                if (source === "browser") browser.tabs.onUpdated.emit(tab.id, {url:tab.url});
                else window.dispatchEvent(new window.Event("popstate"));
            };
            assert.equal(state.enabled, true);
            state.messages.length = 0;
            state.link = "#abc";
            navigate("/pending");
            const intermediate = {...tab};
            assert.equal(state.enabled, false);
            navigate(original.url);
            assert.equal(lookups.length, 0, "return to A requires fresh browser confirmation");
            assert.equal(state.reads, 1);
            if (first === "B") {
                pendingB.resolve(intermediate);
                await settle();
                assert.equal(state.enabled, false);
                assert.equal(state.reads, 1);
            }
            returningA.resolve(original);
            await settle();
            assert.equal(state.enabled, true);
            if (first === "A") {
                pendingB.resolve(intermediate);
                await settle();
            }
            assert.equal(state.reads, 2);
            assert.equal(state.enabled, true);
            assert.match(state.css, /#abc/);
            assert.equal(state.lastPage.path, "/docs");
            assert.deepEqual(state.messages.filter(m => m.type === "start").map(m => m.binding.topLevelURL), [original.url]);
        });
    }
}

test("an unconfirmed return stays inactive until another lifecycle signal", async t => {
    const {browser, state, window, tab, activate} = await setup(t);
    const original = tab.url;
    const get = browser.tabs.get;
    let calls = 0;
    browser.tabs.get = async () => { calls++; throw new Error("unavailable"); };
    for (const url of ["/pending", original]) {
        window.history.replaceState(null, "", url);
        tab.url = window.location.href;
        browser.tabs.onUpdated.emit(tab.id, {url:tab.url});
        await settle();
    }
    assert.equal(calls, 2);
    assert.equal(state.reads, 1);
    assert.equal(state.enabled, false);
    browser.tabs.get = get;
    activate();
    await settle();
    assert.equal(state.reads, 2);
    assert.equal(state.enabled, true);
});
