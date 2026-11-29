import assert from "node:assert/strict";
import { mkdir, mkdtemp, readFile, rm } from "node:fs/promises";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { setImmediate as drain } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import { runInNewContext } from "node:vm";
import { stageMarkerPackage } from "../scripts/marker-only.mjs";

const topURL = "http://127.0.0.1:56712/page.html?inventory=1";
const frameURL = "http://localhost:56712/frame.html";
const extension = "safari-web-extension://fixture/";
const hex32 = /^[0-9a-f]{32}$/;
let directory, workerScript, documentScript;

before(async () => {
    const root = fileURLToPath(new URL("../.build/", import.meta.url));
    await mkdir(root, {recursive: true});
    directory = await mkdtemp(join(root, "marker-routing-"));
    await stageMarkerPackage(directory);
    const path = join(directory, "mv3-marker-only/extension");
    const manifest = JSON.parse(await readFile(join(path, "manifest.json"), "utf8"));
    workerScript = await readFile(join(path, manifest.background.service_worker), "utf8");
    documentScript = await readFile(join(path, manifest.content_scripts[0].js[0]), "utf8");
});
after(async () => { if (directory) await rm(directory, {recursive: true, force: true}); });

function signal() {
    const listeners = [];
    return {addListener(fn) { listeners.push(fn); }, fire(...args) { return listeners.map(fn => fn(...args)); }};
}

function storage() {
    const data = {};
    return {get: async key => ({[key]: structuredClone(data[key])}),
        set: async value => Object.assign(data, structuredClone(value)), remove: async key => { delete data[key]; }};
}

function laboratory({omitDocumentId = false} = {}) {
    const tabs = new Map(), frames = new Map(), granted = new Set(), links = [];
    tabs.set(1, {id: 1, active: true, windowId: 1, incognito: false, url: topURL});
    const stores = {session: storage(), local: storage()};
    const controls = {};
    let worker, editor, serial = 0;

    function startWorker() {
        const runtime = {id: "fixture", getURL: path => extension + path, onConnect: signal(), onMessage: signal()};
        worker = {runtime, storage: stores,
            tabs: {get: async id => ({...tabs.get(id)}), query: async () => [{...tabs.get(1)}],
                onCreated: signal(), onRemoved: signal(), onActivated: signal()},
            permissions: {contains: async query => granted.has(new URL(query.origins[0]).hostname),
                onRemoved: signal(), onAdded: signal()},
            webNavigation: {getAllFrames: async ({tabId}) => [...frames.values()].filter(f => f.tabId === tabId),
                onBeforeNavigate: signal(), onCommitted: signal()},
        };
        runInNewContext(workerScript, {browser: worker, crypto, URL, AbortController, fetch: assert.fail});
        const receiver = signal();
        const states = [];
        editor = {onMessage: receiver, onDisconnect: signal(), sender: {id: runtime.id, url: runtime.getURL("popup.html")},
            name: "probe-editor", states, postMessage(message) { states.push(structuredClone(message)); }, disconnect() {}};
    }

    async function calibrate() {
        worker.runtime.onConnect.fire(editor);
        await drain();
        for (const [role, host] of [["top", "127.0.0.1"], ["frame", "localhost"]]) {
            for (const expected of ["deny", "allow"]) {
                if (expected === "allow") granted.add(host);
                else granted.delete(host);
                editor.onMessage.fire({type: "action", action: "calibrate", value: {role, expected}});
                await drain();
            }
        }
    }

    function open(tabId, frameId = 0, scheme = "light", incognito = false) {
        const url = frameId ? frameURL : topURL, documentId = `fixture-${++serial}`;
        if (!frameId) tabs.set(tabId, {id: tabId, active: true, windowId: tabId, incognito, url});
        const frame = {tabId, frameId, parentFrameId: frameId ? 0 : -1, url, ...(omitDocumentId ? {} : {documentId})};
        const previous = frames.get(`${tabId}/${frameId}`);
        if (previous) worker.webNavigation.onBeforeNavigate.fire(frame);
        frames.set(`${tabId}/${frameId}`, frame);
        worker.webNavigation.onCommitted.fire({...frame, transitionQualifiers: []});
        const sender = {id: "fixture", url, origin: new URL(url).origin, ...(omitDocumentId ? {} : {documentId}), frameId, tab: {...tabs.get(tabId)}};
        const site = {media: {mediaText: ""}, cssRules: [{type: 1, selectorText: ":root",
            style: {getPropertyValue: () => scheme}}]};
        const adopted = [], history = [];
        const doc = Object.assign(new EventTarget(), {readyState: "complete", documentElement: {}, styleSheets: [site],
            querySelectorAll: () => [],
            defaultView: {getComputedStyle: () => ({color: "rgb(24, 35, 50)", backgroundColor: "rgb(250, 250, 250)"})}});
        // Keep an independent live list for each VM, including across the cleanup setter.
        Object.defineProperty(doc, "adoptedStyleSheets", {get: () => adopted, set(list) { adopted.splice(0, adopted.length, ...list); }});
        const win = new EventTarget();
        win.top = frameId ? {} : win;
        let poll;
        const page = {sender, adopted, history, ordinary: [],
            get link() { return history.at(-1); }, change(value) { scheme = value; poll(); },
            focus() { win.dispatchEvent(new Event("focus")); },
        };
        const runtime = {
            connect({name}) {
                assert.match(name, /^probe-document:[0-9a-f]{32}$/);
                const host = worker, inbound = signal(), outbound = signal();
                const ended = signal(), peerEnded = signal();
                const link = {name, sender, toWorker: [], toContent: [], closed: false,
                    deliver: msg => inbound.fire(structuredClone(msg)),
                    submit: msg => outbound.fire(structuredClone(msg)),
                    last(type) { return this.toContent.findLast(msg => msg.type === type); },
                    close() {
                        if (link.closed) return;
                        link.closed = true;
                        if (!controls.delayDisconnect?.(page)) ended.fire();
                        peerEnded.fire();
                    },
                };
                links.push(link); history.push(link);
                // A browser queues messages sent by onConnect until connect() returns to the document.
                let connecting = true;
                host.runtime.onConnect.fire({name, sender: structuredClone(sender), onMessage: outbound, onDisconnect: peerEnded,
                    disconnect: link.close, postMessage(message) {
                        if (link.closed) throw new Error("port closed");
                        const copy = structuredClone(message);
                        link.toContent.push(copy);
                        if (controls.hold?.(page, copy)) return;
                        if (connecting) queueMicrotask(() => { if (!link.closed) link.deliver(copy); });
                        else link.deliver(copy);
                    }});
                connecting = false;
                return {onMessage: inbound, onDisconnect: ended, disconnect: link.close, postMessage(message) {
                    if (link.closed) throw new Error("port closed");
                    const copy = structuredClone(message);
                    link.toWorker.push(copy);
                    controls.onContentSend?.(page, copy);
                    if (!link.closed && !controls.holdToWorker?.(page, copy)) link.submit(copy);
                }};
            },
            async sendMessage(message) {
                const record = {request: structuredClone(message)};
                page.ordinary.push(record);
                const [reply] = worker.runtime.onMessage.fire(record.request, structuredClone(sender));
                record.reply = structuredClone(await reply);
                return record.reply;
            },
        };
        const world = {document: doc, window: win, URL, crypto, performance, location: new URL(url),
            browser: {runtime}, CSSStyleSheet: class {media = {mediaText: ""}; cssRules = []; replaceSync() {}},
            MutationObserver: class {observe() {} disconnect() {}}, matchMedia: () => ({matches: true, addListener() {}}),
            setInterval(fn) { poll = fn; }, fetch: assert.fail};
        runInNewContext(documentScript, world, {contextCodeGeneration: {strings: false, wasm: false}});
        page.diagnostics = () => world.safariProbeDiagnostics();
        return page;
    }

    startWorker();
    return {open, controls, calibrate, get worker() { return worker; },
        get latestState() { return editor.states.findLast(message => message.type === "state"); },
        async refreshEditor() {
            editor.onMessage.fire({type: "action", action: "refresh"});
            await drain();
        },
        async pause(value) {
            editor = {...editor, onMessage: signal(), onDisconnect: signal()};
            worker.runtime.onConnect.fire(editor);
            await drain();
            editor.onMessage.fire({type: "action", action: "pause", value});
            await drain();
        },
        async restart() {
            for (const link of links) link.close();
            await drain();
            startWorker();
            await calibrate();
        },
        revokeFrame() { granted.delete("localhost"); worker.permissions.onRemoved.fire({origins: ["http://localhost/*"]}); },
        restoreFrame() { granted.add("localhost"); worker.permissions.onAdded.fire({origins: ["http://localhost/*"]}); },
    };
}

function assertBound(page) {
    const link = page.link, challenge = link.last("challenge")?.challenge;
    assert.match(challenge ?? "", hex32, "worker must issue a challenge on this port");
    const ready = link.toWorker.find(m => m.type === "ready");
    assert.ok(ready, "content must confirm the ordinary registration reply");
    const {registration, connection, instance} = ready;
    assert.match(registration, hex32);
    assert.match(connection, hex32);
    assert.equal(link.name, `probe-document:${connection}`);
    assert.ok(instance);
    const ordinary = page.ordinary.find(r => r.request.challenge === challenge && r.request.connection === connection);
    assert.deepEqual(ordinary?.request, {type: "register-document", registration, connection, challenge});
    assert.deepEqual({type: ordinary.reply?.type, registration: ordinary.reply?.registration,
        connection: ordinary.reply?.connection, challenge: ordinary.reply?.challenge, instance: ordinary.reply?.instance},
    {type: "registered", registration, connection, challenge, instance});
    const diagnosticAliases = ordinary.reply?.diagnostics;
    assert.deepEqual(Object.keys(diagnosticAliases ?? {}).sort(),
        ["connectionAlias", "documentAlias", "registrationAlias", "tabAlias", "workerAlias"].sort());
    assert.match(diagnosticAliases.workerAlias, /^W-[a-f0-9]{8}$/);
    assert.match(diagnosticAliases.tabAlias, /^T-[a-f0-9]{8}-[1-9][0-9]*$/);
    assert.match(diagnosticAliases.documentAlias, /^D-[a-f0-9]{8}-[1-9][0-9]*$/);
    assert.match(diagnosticAliases.connectionAlias, /^C-[a-f0-9]{8}-[1-9][0-9]*$/);
    assert.match(diagnosticAliases.registrationAlias, /^R-[a-f0-9]{8}-[1-9][0-9]*$/);
    const namespace = diagnosticAliases.workerAlias.slice(2);
    assert.ok(diagnosticAliases.tabAlias.startsWith(`T-${namespace}-`));
    assert.ok(diagnosticAliases.documentAlias.startsWith(`D-${namespace}-`));
    assert.ok(diagnosticAliases.connectionAlias.startsWith(`C-${namespace}-`));
    assert.ok(diagnosticAliases.registrationAlias.startsWith(`R-${namespace}-`));
    for (const raw of [registration, connection, instance, "fixture-1"]) {
        assert.equal(JSON.stringify(diagnosticAliases).includes(raw), false);
    }
    for (const message of [...link.toContent.filter(m => m.type !== "challenge"), ...link.toWorker.filter(m => m.type !== "ready")]) {
        assert.deepEqual([message.registration, message.connection, message.instance], [registration, connection, instance], message.type);
    }
    return {registration, connection, instance, diagnostics: diagnosticAliases};
}

test("popup diagnostics correlate the published decision with its registered receiver and marker", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const page = lab.open(1);
    await drain();

    const binding = assertBound(page);
    const local = page.diagnostics();
    const privatePage = lab.open(2, 0, "light", true);
    await drain();
    const privateAliases = assertBound(privatePage).diagnostics;
    assert.notEqual(privateAliases.workerAlias, binding.diagnostics.workerAlias,
        "regular and private documents use separate worker aliases");
    for (const name of ["tabAlias", "documentAlias", "connectionAlias", "registrationAlias"]) {
        assert.notEqual(privateAliases[name], binding.diagnostics[name], `${name} is scoped to its privacy context`);
    }
    await lab.refreshEditor();
    const state = lab.latestState;
    assert.ok(state, "the popup receives worker state for the active fixture tab");
    assert.deepEqual(Object.keys(state.diagnostics).sort(), ["documents", "popupBinding", "workerAlias"].sort());
    assert.match(state.diagnostics.workerAlias, /^W-[a-f0-9]{8}$/);
    assert.equal(state.diagnostics.workerAlias, binding.diagnostics.workerAlias);
    assert.deepEqual(Object.keys(state.diagnostics.popupBinding).sort(),
        ["connectionAlias", "registered", "tabAlias", "topDocumentAlias"].sort());

    const receiver = local.identity;
    assert.equal(local.registered, true);
    assert.deepEqual([receiver.workerAlias, receiver.tabAlias, receiver.documentAlias,
        receiver.connectionAlias, receiver.registrationAlias],
    [binding.diagnostics.workerAlias, binding.diagnostics.tabAlias, binding.diagnostics.documentAlias,
        binding.diagnostics.connectionAlias, binding.diagnostics.registrationAlias]);

    const popup = state.diagnostics.popupBinding;
    assert.deepEqual(popup, {tabAlias: receiver.tabAlias, topDocumentAlias: receiver.documentAlias,
        connectionAlias: receiver.connectionAlias, registered: true});
    const [document] = state.diagnostics.documents.filter(item => item.documentAlias === receiver.documentAlias);
    assert.deepEqual(Object.keys(document).sort(), ["acceptedDecision", "connectionAlias", "documentAlias", "frame",
        "localReport", "marker", "publishedDecision", "registered", "registrationAlias", "tabAlias"].sort());
    assert.equal(state.diagnostics.documents.some(item => item.documentAlias === privatePage.diagnostics().identity.documentAlias), false,
        "the regular popup does not include diagnostics from the separate private context");
    assert.equal(document.tabAlias, receiver.tabAlias);
    assert.equal(document.connectionAlias, receiver.connectionAlias);
    assert.equal(document.registrationAlias, receiver.registrationAlias);
    const decisionTuple = value => [value?.revision, value?.inputRevision, value?.enabled];
    assert.deepEqual(decisionTuple(document.publishedDecision), decisionTuple(local.acceptedDecision));
    assert.deepEqual(decisionTuple(document.acceptedDecision), decisionTuple(local.acceptedDecision));
    assert.deepEqual([document.localReport.inputRevision, document.localReport.nativeDark, document.localReport.systemDark],
        [local.localReport.inputRevision, local.localReport.nativeDark, local.localReport.systemDark]);
    assert.deepEqual([document.marker.occurrences, document.marker.foreground, document.marker.background],
        [local.marker.occurrences, local.marker.foreground, local.marker.background]);
    assert.equal(document.publishedDecision.enabled, true, "positive control publishes an enabled decision");
    assert.equal(document.marker.occurrences, 1, "the receiver owns one marker in this document");
    for (const raw of [binding.registration, binding.connection, binding.instance, "fixture-1"]) {
        assert.equal(JSON.stringify(state.diagnostics).includes(raw), false);
    }
});

test("popup marker state follows the owned removal trace when the local read is delayed", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const page = lab.open(1);
    await drain();
    assert.equal(page.adopted.length, 1);

    lab.controls.holdToWorker = (target, message) =>
        target === page && message.type === "trace" && message.event === "native-dark-read";
    page.change("dark");
    await drain();
    assert.equal(page.adopted.length, 0, "the receiver removed its marker");

    lab.controls.holdToWorker = undefined;
    await lab.refreshEditor();
    const [document] = lab.latestState.diagnostics.documents;
    assert.equal(document.publishedDecision.enabled, false);
    assert.equal(document.marker.occurrences, 0, "the popup snapshot consumes the marker-removal trace");
});

test("popup records a delayed receiver acceptance after a newer decision was published", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const acknowledgements = [];
    lab.controls.holdToWorker = (target, message) => {
        if (message.type === "trace" && message.event === "content-decision") {
            acknowledgements.push({target, message});
            return true;
        }
        return false;
    };
    const page = lab.open(1);
    await drain();
    page.change("dark");
    await drain();
    const messages = acknowledgements.map(({message}) => message);
    const allow = messages.find(message => message.fields.enabled);
    const deny = messages.findLast(message => !message.fields.enabled);
    assert.ok(allow && deny, "the receiver accepted its allow and subsequent deny");
    assert.equal(deny.fields.revision, page.link.last("decision").revision,
        "the latest deny acknowledgment matches the worker's latest publication");

    lab.controls.holdToWorker = undefined;
    page.link.submit(allow);
    await drain();
    await lab.refreshEditor();
    let [document] = lab.latestState.diagnostics.documents;
    assert.equal(document.publishedDecision.revision, deny.fields.revision);
    assert.deepEqual(document.acceptedDecision, {
        revision: allow.fields.revision, inputRevision: allow.fields.inputRevision, enabled: true,
    }, "the receiver's delayed acceptance remains observable against the newer publication");

    page.link.submit(deny);
    await drain();
    await lab.refreshEditor();
    [document] = lab.latestState.diagnostics.documents;
    assert.deepEqual(document.acceptedDecision, {
        revision: deny.fields.revision, inputRevision: deny.fields.inputRevision, enabled: false,
    }, "the later accepted decision advances the observed receiver state");
});

test("two top documents on one worker ignore each other's decisions before and after their own decision", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const first = lab.open(1);
    await drain();
    const allow = first.link.last("decision");
    assert.equal(allow?.enabled, true, "positive worker control");
    lab.controls.hold = (page, msg) => page.sender.tab.id === 2 && msg.type === "decision";
    const second = lab.open(2, 0, "dark");
    await drain();
    const deny = second.link.last("decision");
    assert.equal(deny?.enabled, false);
    second.link.deliver(allow);
    assert.equal(second.adopted.length, 0, "foreign enable before first own decision");
    second.link.deliver(deny);
    const marker = first.adopted[0];
    first.link.deliver(deny);
    assert.equal(first.adopted[0], marker, "foreign disable after own enable");
    lab.controls.hold = undefined;
    first.change("dark"); await drain();
    first.change("light"); await drain();
    second.link.deliver(first.link.last("decision"));
    assert.equal(second.adopted.length, 0, "foreign enable after own denial");
    second.change("light"); await drain();
    assert.equal(second.adopted.length, 1, "later authentic enable recovers");
    const a = assertBound(first), b = assertBound(second);
    assert.equal(a.instance, b.instance);
    assert.notEqual(a.registration, b.registration);
    assert.notEqual(a.connection, b.connection);
    const delivered = second.link.toWorker.findLast(message =>
        message.type === "trace" && message.event === "foreign-delivery-rejected");
    assert.ok(delivered, "an identified foreign decision is reported over the current registered connection");
    assert.deepEqual([delivered.fields.workerAlias, delivered.fields.tabAlias, delivered.fields.documentAlias,
        delivered.fields.connectionAlias, delivered.fields.registrationAlias],
    [b.diagnostics.workerAlias, b.diagnostics.tabAlias, b.diagnostics.documentAlias,
        b.diagnostics.connectionAlias, b.diagnostics.registrationAlias]);
    await lab.refreshEditor();
    const observed = lab.latestState.observations.findLast(row =>
        row.event === "foreign-delivery-rejected" && row.documentAlias === b.diagnostics.documentAlias);
    assert.ok(observed, "the worker records the rejection under the browser-identified receiver");
    assert.deepEqual([observed.workerAlias, observed.tabAlias, observed.connectionAlias, observed.registrationAlias],
        [b.diagnostics.workerAlias, b.diagnostics.tabAlias, b.diagnostics.connectionAlias, b.diagnostics.registrationAlias]);
    for (const raw of [a.registration, a.connection, a.instance, b.registration, b.connection, b.instance, "fixture-1"]) {
        assert.equal(JSON.stringify(observed).includes(raw), false);
    }
});

test("frame and top reports stay with their browser-identified document and real revocation tears down immediately", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const top = lab.open(1); await drain();
    const child = lab.open(1, 1); await drain();
    assert.equal(top.adopted.length, 1);
    assert.equal(child.adopted.length, 1);
    const topMarker = top.adopted[0], childMarker = child.adopted[0];
    child.change("dark"); await drain();
    const childReport = child.link.toWorker.findLast(m => m.type === "report");
    assert.equal(childReport.nativeDark, "dark");
    top.link.submit(childReport);
    await drain();
    assert.equal(top.adopted[0], topMarker, "a foreign dark report cannot change the top decision");
    child.change("light"); await drain();
    assert.notEqual(child.adopted[0], childMarker);
    lab.revokeFrame();
    assert.equal(child.adopted.length, 0, "cleanup before the worker's asynchronous permission refresh");
    const revoke = child.link.last("decision");
    assert.equal(revoke.enabled, false);
    await drain();
    assert.equal(top.adopted.length, 1);
    assert.equal(child.adopted.length, 0);
    top.link.deliver(revoke);
    assert.equal(top.adopted.length, 1);
    lab.restoreFrame(); await drain();
    assert.equal(child.adopted.length, 1);
    assertBound(top); assertBound(child);
});

test("a copied challenge cannot bind the other sender; only its own proof and ready unlock a decision", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const first = lab.open(1); await drain();
    const bound = assertBound(first);
    lab.controls.hold = (page, message) => page.sender.tab.id === 2 && message.type === "challenge";
    const second = lab.open(2); await drain();
    const own = second.link.last("challenge"), foreign = first.link.last("challenge");
    assert.notEqual(own.challenge, foreign.challenge);
    second.link.deliver(foreign);
    second.link.deliver(foreign);
    await drain();
    assert.deepEqual(second.ordinary, []);
    assert.equal(second.link.toWorker.length, 0);
    const light = first.link.last("decision");
    second.link.deliver(light);
    assert.equal(second.adopted.length, 0);
    assert.equal(second.link.closed, false);

    lab.controls.holdToWorker = (page, m) => page === second && m.type === "ready";
    second.link.deliver(own);
    await drain();
    const binding = assertBound(second);
    assert.notEqual(binding.connection, bound.connection);
    assert.equal(second.link.last("decision"), undefined, "worker ignored reports before ready");
    second.link.submit(first.link.toWorker.find(m => m.type === "ready"));
    await drain();
    assert.equal(second.link.last("decision"), undefined);
    const report = second.link.toWorker.find(m => m.type === "report");
    second.link.submit(second.link.toWorker.find(m => m.type === "ready"));
    second.link.submit(report);
    await drain();
    assert.equal(second.link.last("decision").enabled, true);
    assert.equal(second.adopted.length, 1);
    second.link.deliver(foreign); await drain();
    assert.equal(second.link.closed, false);
    assert.equal(second.link.toWorker.filter(m => m.type === "ready").length, 1);
});

test("a genuine disabled decision and dark report cannot preempt a peer's first enabled decision and report", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const dark = lab.open(1, 0, "dark"); await drain();
    dark.change("light"); await drain();
    dark.change("dark"); await drain();
    const deny = dark.link.last("decision"), foreignReport = dark.link.toWorker.findLast(m => m.type === "report");
    assert.equal(deny.enabled, false);
    lab.controls.holdToWorker = (page, msg) => page.sender.tab.id === 2 && msg.type === "report";
    lab.controls.hold = (page, msg) => page.sender.tab.id === 2 && msg.type === "decision";
    const light = lab.open(2); await drain();
    light.link.deliver(deny);
    light.link.submit(foreignReport);
    const ownReport = light.link.toWorker.findLast(m => m.type === "report");
    assert.ok(foreignReport.inputRevision > ownReport.inputRevision);
    light.link.submit(ownReport);
    await drain();
    const allow = light.link.last("decision");
    assert.equal(allow.inputRevision, ownReport.inputRevision, "genuine first report survived higher foreign input revision");
    assert.equal(allow.enabled, true);
    light.link.deliver(allow);
    assert.equal(light.adopted.length, 1);
});

for (const order of ["before", "after"]) {
    test(`a stale document receiving the challenge ${order} replacement registration cannot claim or retire it`, async () => {
        const lab = laboratory({omitDocumentId: true});
        await lab.calibrate();
        const old = lab.open(1); await drain();
        const previous = assertBound(old);
        lab.controls.delayDisconnect = page => page === old;
        lab.controls.hold = (_, message) => message.type === "challenge";
        const fresh = lab.open(1); await drain();
        assert.deepEqual(fresh.sender, old.sender);
        assert.equal("documentId" in fresh.sender, false);
        const challenge = fresh.link.last("challenge");
        if (order === "after") {
            fresh.link.deliver(challenge);
            await drain();
            assertBound(fresh);
        }
        const priorRequests = old.ordinary.length;
        old.link.deliver(challenge);
        await drain();
        assert.equal(old.ordinary.length, priorRequests);
        // Exercise the worker check independently of the content receiver's rejection.
        const [reply] = lab.worker.runtime.onMessage.fire({...old.ordinary.at(-1).request, challenge: challenge.challenge}, old.sender);
        assert.equal(await reply, undefined);
        if (order === "before") {
            assert.equal(fresh.link.last("decision"), undefined);
            fresh.link.deliver(challenge);
            await drain();
        }
        assert.equal(fresh.link.closed, false);
        assert.notEqual(assertBound(fresh).connection, previous.connection);
        assert.equal(fresh.adopted.length, 1);
    });
}

test("same-URL frame replacement preserves the parent and rejects both occupants' stale deliveries", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const top = lab.open(1); await drain();
    const old = lab.open(1, 1); await drain();
    const retired = old.link.last("decision"), oldBound = assertBound(old);
    const topMarker = top.adopted[0];
    const fresh = lab.open(1, 1, "dark"); await drain();
    const freshBound = assertBound(fresh);
    assert.equal(old.link.closed, true);
    assert.equal(old.adopted.length, 0);
    assert.notEqual(freshBound.registration, oldBound.registration);
    assert.notEqual(freshBound.connection, oldBound.connection);
    fresh.link.deliver(retired);
    old.link.deliver(fresh.link.last("decision"));
    assert.equal(fresh.adopted.length, 0);
    assert.equal(old.adopted.length, 0);
    fresh.change("light"); await drain();
    assert.equal(fresh.adopted.length, 1);
    assert.equal(top.adopted[0], topMarker);
});

test("a fresh worker re-registers the same documents and rejects old worker traffic on the new ports", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const a = lab.open(1), b = lab.open(2); await drain();
    const old = [assertBound(a), assertBound(b)], prior = a.link.last("decision");
    await lab.restart();
    assert.deepEqual([a.adopted.length, b.adopted.length], [0, 0]);
    a.focus(); b.focus(); await drain();
    const fresh = [assertBound(a), assertBound(b)];
    assert.equal(fresh[0].instance, fresh[1].instance);
    for (const [i, page] of [a, b].entries()) {
        assert.equal(fresh[i].registration, old[i].registration);
        assert.notEqual(fresh[i].connection, old[i].connection);
        assert.notEqual(fresh[i].instance, old[i].instance);
        assert.equal(page.adopted.length, 1);
    }
    const marker = a.adopted[0];
    a.link.deliver(prior);
    assert.equal(a.link.closed, false);
    assert.equal(a.adopted[0], marker);
    a.change("dark"); await drain();
    assert.equal(a.adopted.length, 0);
    a.change("light"); await drain();
    assert.equal(a.adopted.length, 1);
});

test("a real permission event reentering marker preparation cancels that apply and later restoration works", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const top = lab.open(1); await drain();
    const frame = lab.open(1, 1, "dark"); await drain();
    let invalidations = 0;
    lab.controls.onContentSend = (page, message) => {
        if (page === frame && message.event === "marker-stage" && message.fields.result === "prepared") {
            invalidations++;
            lab.revokeFrame();
        }
    };
    frame.change("light"); await drain();
    assert.equal(invalidations, 1);
    assert.equal(frame.adopted.length, 0);
    assert.equal(frame.link.toWorker.some(m => m.event === "marker-inserted"), false);
    assert.equal(top.adopted.length, 1);
    delete lab.controls.onContentSend;
    lab.restoreFrame(); await drain();
    assert.equal(frame.adopted.length, 1);
    assertBound(frame);
});

test("missing and conflicting authority on an addressed connection retire only that tab; fresh handshakes recover", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const a = lab.open(1), b = lab.open(2); await drain();
    const peer = b.adopted[0], stable = assertBound(a).registration;
    for (const [direction, field] of [["deliver", "instance"], ["submit", "registration"]]) {
        const old = a.link, binding = assertBound(a);
        const original = direction === "deliver" ? old.last("decision") : old.toWorker.findLast(m => m.type === "report");
        const message = {...original};
        if (field === "instance") delete message.instance;
        else message.registration = assertBound(b).registration;
        old[direction](message);
        assert.equal(a.adopted.length, 0);
        assert.equal(old.closed, true);
        assert.equal(b.adopted[0], peer);
        a.focus(); await drain();
        const fresh = assertBound(a);
        assert.equal(fresh.registration, stable);
        assert.notEqual(fresh.connection, binding.connection);
        assert.equal(a.adopted.length, 1);
    }
});

test("the worker independently checks ordinary sender coordinates and retires conflicting claims", async () => {
    const lab = laboratory();
    await lab.calibrate();
    const a = lab.open(1), b = lab.open(2); await drain();
    const identity = assertBound(a), other = assertBound(b);
    const request = a.ordinary.find(r => r.reply?.type === "registered").request;
    for (const changed of [{tab: b.sender.tab}, {frameId: 5}, {url: frameURL}, {documentId: b.sender.documentId}]) {
        const [result] = lab.worker.runtime.onMessage.fire(request, {...a.sender, ...changed});
        assert.notEqual((await result)?.type, "registered");
        assert.equal(a.link.closed, false);
        assert.equal(b.link.closed, false);
    }
    const [foreign] = lab.worker.runtime.onMessage.fire({...request, connection: other.connection}, a.sender);
    assert.equal(await foreign, undefined);
    assert.equal(a.link.closed, false);
    assert.equal(b.link.closed, false);
    const [conflict] = lab.worker.runtime.onMessage.fire({...request, registration: other.registration}, a.sender);
    assert.notEqual((await conflict)?.type, "registered");
    assert.equal(a.link.closed, true);
    assert.equal(a.adopted.length, 0);
    a.focus(); await drain();
    assert.notEqual(assertBound(a).connection, identity.connection);
    assert.equal(a.adopted.length, 1);
});

test("newer peer decisions leave the local watermark intact for both enable and disable", async () => {
    const lab = laboratory();
    await lab.calibrate();
    lab.controls.hold = (page, msg) => page.sender.tab.id === 1 && msg.type === "decision";
    const a = lab.open(1); await drain();
    const b = lab.open(2); await drain();
    function deliverPair(enabled) {
        const local = a.link.last("decision"), peer = b.link.last("decision");
        assert.equal(local.instance, peer.instance);
        assert.equal(local.inputRevision, peer.inputRevision);
        assert.equal(local.enabled, enabled);
        assert.equal(peer.enabled, enabled);
        assert.ok(peer.revision > local.revision);
        const before = [...a.adopted];
        a.link.deliver(peer);
        assert.deepEqual(a.adopted, before);
        a.link.deliver(local);
        assert.equal(a.adopted.length, Number(enabled));
    }
    deliverPair(true);
    await lab.pause(true);
    deliverPair(false);
    await lab.pause(false);
    deliverPair(true);
    assert.equal(b.adopted.length, 1);
});
