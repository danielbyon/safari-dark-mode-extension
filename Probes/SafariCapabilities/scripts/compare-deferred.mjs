import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { Session } from "node:inspector/promises";
import { resolve } from "node:path";
import { setImmediate as nextTurn } from "node:timers/promises";
import { pathToFileURL } from "node:url";
import { createContext, Script } from "node:vm";
import { DEFAULT_ORIGINS } from "../fixtures/origins.mjs";
import { buildDeferred } from "./build-deferred.mjs";
import { startDocument } from "./document-start-fixture.mjs";

const cases = ["never-authorized", "obsolete-input", "delivered-revocation", "url-changed", "system-changed",
    "native-dark-changed", "new-dark-site-sheet", "revoked-during-enable-attempt", "disconnected", "pending-revocation", "current", "superseded-during-send", "expired-before-register", "expired-before-apply"];

async function exercise(script, scenario) {
    const document = startDocument();
    Object.defineProperty(document, "head", {value: null, writable: false});
    document.documentElement.getAttribute = () => null;
    const createdElements = [];
    const createElement = document.createElement.bind(document);
    document.createElement = tag => {
        createdElements.push(tag);
        return createElement(tag);
    };
    let scheme = "light";
    const siteSheet = getPropertyValue => ({media: {mediaText: ""}, cssRules: [{type: 1, selectorText: ":root",
        style: {getPropertyValue}}]});
    document.styleSheets = [siteSheet(() => scheme)];
    const media = {matches: true, addListener() {}};
    const location = new URL("/page.html", DEFAULT_ORIGINS.top);
    const rows = [], received = [], listeners = [], observers = new Set();
    let deliver, disconnect, pendingRevocation, afterNestedRevocation;
    let authority = scenario === "never-authorized" ? "denied" : "granted";
    const denial = {type: "decision", revision: 2, enabled: false, renderer: "candidate", privileged: false,
        inputRevision: 1, reason: "permission", fix: false};
    const runtime = {
        connect({name}) {
            assert.equal(name, "probe-document");
            return {
                postMessage(message) {
                    rows.push(message);
                    if (scenario === "revoked-during-enable-attempt" && message.event === "candidate-enable-attempt") {
                        authority = "revoked";
                        deliver(denial);
                        afterNestedRevocation = snapshot();
                    }
                },
                onMessage: {addListener(fn) { deliver = fn; }},
                onDisconnect: {addListener(fn) { disconnect = fn; }},
                disconnect() { disconnect(); },
            };
        },
        onMessage: {addListener(fn) { listeners.push(fn); }},
        sendMessage({type, id, phase}) {
            if (type !== "probe-echo" || !Number.isSafeInteger(id)) return;
            if (phase !== undefined && !["before-import", "after-import", "after-disable"].includes(phase)) return;
            const receiverCount = 1 + received.filter(row => row.id === id).length;
            received.push({id, phase, receiverCount});
            if (phase === "before-import") {
                // Change inputs during the native send, before the loader's last local check.
                if (scenario === "url-changed") location.hash = "next";
                if (scenario === "system-changed") media.matches = false;
                if (scenario === "native-dark-changed") scheme = "dark";
                if (scenario === "new-dark-site-sheet") document.styleSheets.push(siteSheet(() => "dark"));
                if (scenario === "disconnected") disconnect();
                if (scenario === "superseded-during-send" && received.length === 1) deliver({...decision, revision: 2});
                if (scenario === "delivered-revocation" || scenario === "pending-revocation") {
                    authority = "revoked";
                    if (scenario === "delivered-revocation") deliver(denial);
                    else pendingRevocation = denial;
                }
            }
            if (phase === "after-import" && scenario === "expired-before-register") {
                authority = "revoked";
                deliver(denial);
            }
            return Promise.resolve({type, id, phase, receiverCount});
        },
    };
    const originalSend = runtime.sendMessage;
    const originalAdd = runtime.onMessage.addListener;
    const world = {
        document, location, URL, CustomEvent, Blob, AbortController, crypto, performance,
        addEventListener() {}, removeEventListener() {}, cancelAnimationFrame() {}, setInterval() {},
        MutationObserver: class {
            observe() { observers.add(this); }
            disconnect() { observers.delete(this); }
            takeRecords() { return []; }
        },
        matchMedia: () => media, chrome: {runtime}, browser: {runtime},
    };
    world.window = world.self = world.top = world;
    function snapshot() {
        return {
            authority, undelivered: Boolean(pendingRevocation),
            sendReplaced: runtime.sendMessage !== originalSend, addListenerReplaced: runtime.onMessage.addListener !== originalAdd,
            nativeListeners: listeners.length, activeObservers: observers.size, publicGlobal: Object.hasOwn(world, "DarkReader"),
            registrations: rows.filter(row => row.event === "deferred-registered").length,
            fallback: Boolean(document.querySelector(".darkreader--fallback")?.textContent),
        };
    }
    const realm = createContext(world, {codeGeneration: {strings: false, wasm: false}});
    new Script(script, {filename: scenario}).runInContext(realm, {timeout: 5000});
    assert.equal(rows.filter(row => row.type === "hello").length, 1);
    document.readyState = "interactive";
    document.dispatchEvent(new Event("DOMContentLoaded"));
    const report = rows.findLast(row => row.type === "report");
    assert.equal(report.nativeDark, "light");
    const atEntry = snapshot();
    const decision = {type: "decision", revision: 1, inputRevision: report.inputRevision, renderer: "candidate",
        enabled: true, privileged: false, reason: "active", fix: true,
        appearance: {mode: "adaptive", theme: "graphite", brightness: 100, linkColor: "#336699"}};
    let deniedMessages;
    if (scenario === "never-authorized") {
        // Use the ordered comparison's ordinary sender on both sides of a denied decision.
        const probe = {messages: [], pending: []};
        world.offlineProbe = probe;
        const before = await readFile(new URL("../tests/ordered-umd/before.js", import.meta.url), "utf8");
        new Script(before).runInContext(realm);
        deliver(denial);
        probe.send("before-import");
        await Promise.all(probe.pending);
        const [beforeDenial, afterDenial] = probe.messages;
        deniedMessages = [{...beforeDenial, timing: "before denial"}, {...afterDenial, timing: "after denial"}];
    } else if (scenario === "obsolete-input") deliver({...decision, inputRevision: report.inputRevision - 1});
    else deliver(decision);
    const afterDecision = snapshot();
    if (scenario === "expired-before-apply") {
        authority = "revoked";
        deliver(denial);
    }
    await nextTurn();
    const afterApply = snapshot();
    if (scenario === "current") {
        // A replay on the same port must be ignored. A fresh revision reuses the registered adapter.
        deliver(decision);
        deliver({...decision, revision: 2});
    }
    if (pendingRevocation) {
        const message = pendingRevocation;
        pendingRevocation = undefined;
        deliver(message);
    } else if (["current", "superseded-during-send", "new-dark-site-sheet"].includes(scenario)) {
        deliver({...denial, revision: 3, reason: "paused"});
    }
    await nextTurn();
    const end = snapshot();
    const observations = world.safariProbeObservations();
    // Keep every trace after the nested delivery begins, including the teardown and the resumed apply.
    const attempt = observations.findIndex(row => row.event === "candidate-enable-attempt");
    const events = observations.filter((row, i) => (afterNestedRevocation && i >= attempt) ||
        /^(content-decision|deferred-|candidate-enabl|candidate-disabl)/.test(row.event))
        .map(({event, fields}) => ({event, ...fields}));
    const messages = observations.filter(row => row.event === "ordinary-message").map(({fields}) => {
        const {phase, id, returned} = fields;
        const reply = observations.find(row => row.event === "ordinary-reply" && row.fields.id === id);
        return {phase, id, returned, reply: reply ? (reply.fields.echoed ? "echoed" : "mismatch") : "unavailable",
            replyReceiverCount: reply?.fields.receiverCount ?? null};
    });
    assert.equal(rows.some(row => ["render-error", "teardown-error", "deferred-failed"].includes(row.event)), false);
    assert.equal(rows.some(row => row.type === "read"), false);
    assert.equal(events.some(row => row.event.endsWith("-failed")), false);
    assert.ok(!createdElements.includes("script"));
    return {scenario, connections: rows.filter(row => row.type === "hello").length, initialReport: report,
        atEntry, afterDecision, afterApply, end, events, messages: deniedMessages ?? messages, received, createdElements,
        ...(afterNestedRevocation && {afterNestedRevocation}),
        ...(scenario === "new-dark-site-sheet" && {siteSheets: {
            rootColorSchemes: document.styleSheets.map(sheet => sheet.cssRules[0].style.getPropertyValue("color-scheme")),
            reports: rows.filter(row => row.type === "report"),
        }}),
    };
}

// V8 can omit a nested function when its enclosing factory never ran. In that case
// the enclosing zero-count range proves the nested body was unreachable.
function entryCount(script, ranges, signature) {
    const offset = script.indexOf(signature);
    assert.ok(offset >= 0 && offset === script.lastIndexOf(signature), signature);
    const entry = ranges.find(range => range.startOffset === offset);
    if (entry) return entry.count;
    assert.ok(ranges.some(range => range.startOffset < offset && offset < range.endOffset && range.count === 0),
        `Missing function coverage for ${signature}`);
    return 0;
}

export async function compareDeferred() {
    const {script, provenance} = await buildDeferred();
    const inspector = new Session();
    inspector.connect();
    try {
        await inspector.post("Profiler.enable");
        await inspector.post("Profiler.startPreciseCoverage", {callCount: true, detailed: false});
        const runs = [];
        for (const scenario of cases) {
            const run = await exercise(script, scenario);
            const {result} = await inspector.post("Profiler.takePreciseCoverage");
            const coverage = result.find(item => item.url === scenario);
            assert.ok(coverage, scenario);
            const ranges = coverage.functions.map(fn => fn.ranges[0]);
            run.calls = Object.fromEntries(Object.entries({
                factory: "function(exports2) {", registerFetch: "function setFetchMethod$1(",
                enable: "function enable(themeOptions", disable: "function disable()",
                createProxyScript: "function createOrUpdateScript(",
            }).map(([name, signature]) => [name, entryCount(script, ranges, signature)]));
            runs.push(structuredClone(run));
        }
        return {environment: "Node VM with synthetic document and port", rendering: "head fixed at null",
            authority: "The content check uses the last delivered decision and live local inputs. Authority changes are synthetic.",
            beforeEcho: "The native send returns before the last check. Its Promise reply is handled later.",
            unqualified: ["Safari grants and revocation timing", "head arrival, headed rendering and generated page proxy",
                "CSSOM, visual output and privileged stylesheet reads"], provenance, runs};
    } finally {
        inspector.disconnect();
    }
}

if (process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === import.meta.url) {
    console.log(JSON.stringify(await compareDeferred(), null, 2));
}
