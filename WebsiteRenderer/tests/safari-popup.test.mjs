import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {setTimeout as delay} from "node:timers/promises";
import {JSDOM} from "jsdom";
import test from "node:test";
import {commitDraft, createPopupClient, createTemporaryActivationStore, popupChannel, samePopupBinding, samePopupEditor, verifyCommittedReceipt} from "../../SafariWebExtension/Resources/src/popup-session.ts";
import {channel, routeDocuments} from "../../SafariWebExtension/Resources/src/browser-authority.ts";
import {installContent} from "../../SafariWebExtension/Resources/src/content.ts";
import {createNativeAccessReader, createPauseEverywhereReader, createPopupWriter, readPauseEverywhereValue} from "../../SafariWebExtension/Resources/src/native-messages.ts";
import {evaluate as realEvaluate} from "../../Experiments/PreferenceContracts/Web/src/resolver.ts";

const sessionID = "00000000-0000-4000-8000-000000000001";
const secondID = "00000000-0000-4000-8000-000000000002";
const firstDocumentID = "de1b4c4e-72b0-4023-8b75-731bf1cb16f0";
const secondDocumentID = "57cc4a93-0df0-448b-bfa1-8dc5bdf5f0ba";
const clone = value => JSON.parse(JSON.stringify(value));

test("production pause adapter distinguishes absent value from failed native reads", async () => {
    const absentRuntime = {
        id:"extension.test",
        async sendNativeMessage(_application,message) {
            return {version:1,requestID:message.requestID,status:"success",snapshot:{
                version:1,revision:0,scope:{kind:"device"},incarnation:"device",fields:{},
            }};
        },
    };
    const absentReader = createPauseEverywhereReader(absentRuntime,() => sessionID);
    assert.equal(await readPauseEverywhereValue(absentReader),false);

    const failedRuntime = {id:"extension.test",async sendNativeMessage() {
        return {version:1,requestID:sessionID,status:"failure",error:"unavailable"};
    }};
    assert.equal(await readPauseEverywhereValue(createPauseEverywhereReader(failedRuntime,() => sessionID)),null);
    const throwingRuntime = {id:"extension.test",async sendNativeMessage() { throw new Error("native unavailable"); }};
    assert.equal(await readPauseEverywhereValue(createPauseEverywhereReader(throwingRuntime,() => sessionID)),null);
});

test("native access reader keeps a late failure from replacing the current document lifecycle", async () => {
    const requests = new Map();
    const runtime = {
        id:"extension.test",
        sendNativeMessage(_application,message) {
            return new Promise(resolve => requests.set(message.requestID,resolve));
        },
    };
    const ids = [sessionID,secondID];
    const readAccess = createNativeAccessReader(runtime,() => ids.shift());
    const olderRead = readAccess();
    const currentRead = readAccess();

    requests.get(secondID)({version:3,requestID:secondID,revision:2,status:"valid",
        evidence:{validity:{kind:"finite",validUntil:4_102_444_800_000}}});
    const current = await currentRead;
    assert.equal(current.status,"valid");
    assert.equal(current.evidence.validity.validUntil,4_102_444_800_000);

    requests.get(sessionID)({version:1,requestID:sessionID,status:"failure",error:"unavailable"});
    assert.deepEqual(await olderRead,current);
});

test("native access reader fails closed on a mismatched reply ID", async () => {
    const runtime = {
        id:"extension.test",
        async sendNativeMessage() {
            return {version:3,requestID:secondID,revision:1,status:"valid",
                evidence:{validity:{kind:"nonExpiring"}}};
        },
    };
    const access = await createNativeAccessReader(runtime,() => sessionID)();
    assert.equal(access.status,"bridge-failure");
    assert.equal(access.evidence,undefined);
});

test("native access reader fails closed on malformed v3 evidence", async () => {
    const runtime = {
        id:"extension.test",
        async sendNativeMessage(_application,message) {
            return {version:3,requestID:message.requestID,revision:1,status:"valid",
                evidence:{validity:{kind:"unknown"}}};
        },
    };
    const access = await createNativeAccessReader(runtime,() => sessionID)();
    assert.equal(access.status,"bridge-failure");
    assert.equal(access.evidence,undefined);
});

test("native access reader sends UUIDs in the native wire format", async () => {
    const upperID = "A1B2C3D4-0000-4000-8000-000000000001";
    let sentID;
    const runtime = {
        id:"extension.test",
        async sendNativeMessage(_application,message) {
            sentID = message.requestID;
            return {version:3,requestID:message.requestID,revision:0,status:"valid",
                evidence:{validity:{kind:"nonExpiring"}}};
        },
    };
    const access = await createNativeAccessReader(runtime,() => upperID)();
    assert.equal(sentID,upperID.toLowerCase());
    assert.equal(access.status,"valid");
});

function eventSource() {
    const listeners = new Set();
    return {
        addListener(listener) { listeners.add(listener); },
        emit(...args) { for (const listener of [...listeners]) listener(...args); },
    };
}

function memoryStorage(initial = {}) {
    const values = clone(initial);
    let setCount = 0;
    let failAt = -1;
    return {
        async get(key) { return Object.hasOwn(values,key) ? {[key]:clone(values[key])} : {}; },
        async set(next) {
            setCount++;
            if (setCount === failAt) throw new Error("write failed");
            Object.assign(values,clone(next));
        },
        async remove(key) { delete values[key]; },
        failOnNextSet(offset = 1) { failAt = setCount + offset; },
        values,
    };
}

class PopupPort {
    name = popupChannel;
    onMessage = eventSource();
    onDisconnect = eventSource();
    sent = [];
    closed = false;
    sender;
    constructor(sender) { this.sender = sender; }
    postMessage(message) { this.sent.push(message); }
    disconnect() { this.closed = true; this.onDisconnect.emit(); }
    receive(message) { this.onMessage.emit(message); }
}

function preferenceProjection(host = "example.test") {
    const hostScope = {kind:"host",host};
    return {
        revision:7,
        paused:false,
        scopes:[
            {scope:{kind:"global"},state:"present",incarnation:"global",fields:{}},
            {scope:{kind:"device"},state:"present",incarnation:"device",fields:{paused:false}},
            {scope:hostScope,state:"absent"},
        ],
        themes:[],
    };
}

function evaluate(input) {
    if (input.op === "matching-scopes") return [{kind:"host",host:new URL(input.url).hostname}];
    if (input.op === "render" || input.op === "resolve") return {
        revision:input.saved.revision,
        quarantined:[],
        activation:"follow-system",
        appearance:{brightness:100},
        sources:{activation:{kind:"device"},brightness:{kind:"theme",themeID:"graphite"}},
    };
    throw new Error(`Unexpected resolver operation: ${input.op}`);
}

function popupBrowser(activeTab, sendNativeMessage) {
    const connect = eventSource();
    const browser = {
        runtime:{
            id:"extension.test",
            getURL:path => `safari-extension://extension.test/${path}`,
            onConnect:connect,
            sendNativeMessage,
        },
        tabs:{
            async query() { return [{...activeTab,active:true}]; },
            async get(id) { return id === activeTab.id ? {...activeTab,active:true} : undefined; },
            onActivated:eventSource(),onUpdated:eventSource(),onRemoved:eventSource(),
        },
        windows:{onFocusChanged:eventSource()},
        permissions:{contains:async () => true,onRemoved:eventSource(),onAdded:eventSource()},
    };
    return {browser,connect};
}

class PortEndpoint {
    name;
    sender;
    onMessage = eventSource();
    onDisconnect = eventSource();
    peer;
    sent = [];
    closed = false;
    constructor(name, sender) { this.name = name; this.sender = sender; }
    postMessage(message) {
        if (this.closed) return;
        this.sent.push(message);
        this.peer?.onMessage.emit(message);
    }
    disconnect() {
        if (this.closed) return;
        this.closed = true;
        this.onDisconnect.emit();
        if (!this.peer?.closed) {
            this.peer.closed = true;
            this.peer.onDisconnect.emit();
        }
    }
}

function connectedPort(connect, name, sender) {
    const background = new PortEndpoint(name,sender);
    const client = new PortEndpoint(name,undefined);
    background.peer = client;
    client.peer = background;
    connect.emit(background);
    return client;
}

function actualPreferenceProjection(revision = 7, hostFields, host = "example.test") {
    const url = `https://${host}/`;
    const matching = realEvaluate({op:"matching-scopes",url});
    const scopes = [
        {scope:{kind:"global"},state:"present",incarnation:"global",fields:{}},
        {scope:{kind:"device"},state:"present",incarnation:"device",fields:{activation:"on"}},
        ...matching.map(scope => scope.kind === "host" && hostFields
            ? {scope,state:"present",incarnation:"00000000-0000-4000-8000-000000000003",fields:{...hostFields}}
            : {scope,state:"absent"}),
    ];
    return {revision,paused:false,scopes,themes:[]};
}

async function popupDOM(connect, nextID, runtimeConnect = () => {}) {
    const html = await readFile(new URL("../../SafariWebExtension/Resources/Generated/popup.html",import.meta.url),"utf8");
    const bundle = await readFile(new URL("../../SafariWebExtension/Resources/Generated/popup.js",import.meta.url),"utf8");
    const dom = new JSDOM(html,{url:"safari-extension://extension.test/Generated/popup.html",runScripts:"outside-only",pretendToBeVisual:true});
    const clients = [];
    Object.defineProperty(dom.window,"browser",{value:{runtime:{connect:({name}) => {
        runtimeConnect();
        const client = connectedPort(connect,name,{
            id:"extension.test",url:"safari-extension://extension.test/Generated/popup.html",
        });
        clients.push(client);
        return client;
    }}}});
    Object.defineProperty(dom.window.crypto,"randomUUID",{value:nextID});
    dom.window.eval(bundle);
    dom.popupPorts = clients;
    return dom;
}

async function waitFor(predicate) {
    for (let attempt = 0; attempt < 100; attempt++) {
        if (predicate()) return;
        await delay(1);
    }
    assert.fail("Timed out waiting for the expected browser event");
}

test("production popup writer binds native conflicts to their transport attempt", async () => {
    const command = {version:1,operationID:sessionID,baseRevision:7,target:{scope:{kind:"global"},expected:"global"},
        action:"edit",edits:{brightness:null}};
    const attempts = [];
    const write = createPopupWriter({id:"extension.test",async sendNativeMessage(application,message) {
        assert.equal(application,"extension.test");
        assert.deepEqual(message,{version:1,operation:"savePopup",requestID:message.requestID,preference:command});
        attempts.push(message.requestID);
        const failure = {version:1,requestID:message.requestID,status:"failure",error:"stale-fields"};
        switch (attempts.length) {
            case 1: return {...failure,requestID:secondID};
            case 2: return {...failure,snapshot:{}};
            case 3: return {...failure,error:"unavailable"};
            case 4: return failure;
            default: return {version:1,requestID:message.requestID,status:"success",snapshot:{
                version:1,operationID:command.operationID,scope:command.target.scope,incarnation:"global",
                revision:8,fields:{contrast:90},
            }};
        }
    }});
    for (const status of ["unavailable","unavailable","unavailable","rejected","saved"])
        assert.equal((await commitDraft(command,write)).status,status);
    assert.equal(new Set(attempts).size,5);
});

test("private popup keeps a rejected draft, retries ambiguity exactly and saves only on explicit resubmission", async t => {
    const tab = {id:72,incognito:true,url:"https://example.test/",windowId:1,active:true};
    const writes = [];
    let projection = actualPreferenceProjection(7);
    const {browser,connect} = popupBrowser(tab,async (_application,message) => {
        const base = {version:1,requestID:message.requestID};
        if (message.operation === "readCommittedAppearance")
            return {...base,operation:message.operation,status:"success",projection:clone(projection)};
        assert.equal(message.operation,"savePopup");
        const command = message.preference;
        writes.push(clone(command));
        if (writes.length === 1) throw new Error("delivery unknown");
        if (writes.length === 2) {
            projection = actualPreferenceProjection(8,{brightness:65});
            return {...base,status:"failure",error:"target-changed"};
        }
        projection = actualPreferenceProjection(9,command.edits);
        return {...base,status:"success",snapshot:{version:1,operationID:command.operationID,revision:9,
            scope:command.target.scope,incarnation:command.target.expected,fields:command.edits}};
    });
    routeDocuments(browser,realEvaluate,async () => ({status:"inactive"}),undefined,createPopupWriter(browser.runtime));
    const page = connectedPort(connect,channel,{id:browser.runtime.id,tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    t.after(() => page.disconnect());
    const dom = await popupDOM(connect,() => globalThis.crypto.randomUUID());
    t.after(() => dom.window.close());
    const document = dom.window.document;
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent === label);
    await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
    assert.match(document.body.textContent,/outside Private Browsing.*sync.*Unsaved adjustments stay temporary/);
    const slider = document.querySelector("#brightness");
    slider.value = "82";
    slider.dispatchEvent(new dom.window.Event("input",{bubbles:true}));
    await waitFor(() => button("Save to this host")?.disabled === false);
    assert.equal(writes.length,0);
    assert.equal(button("Preview").disabled,true);
    button("Save to this host").click();
    const status = () => document.querySelector(".message")?.textContent;
    await waitFor(() => status()?.includes("receipt is unresolved"));
    button("Retry save to this host").click();
    await waitFor(() => status()?.includes("wasn’t saved"));
    assert.equal(writes.length,2);
    assert.deepEqual(writes[0],writes[1]);
    assert.equal(slider.value,"82");
    assert.equal(button("Save to this host").disabled,false);
    button("Save to this host").click();
    await waitFor(() => status()?.includes("receipt matched") || status()?.includes("Save completed"));
    assert.match(status(),/receipt matched/);
    assert.equal(writes.length,3);
    assert.notEqual(writes[2].operationID,writes[1].operationID);
    assert.equal(writes[2].baseRevision,8);
    assert.equal(writes[2].target.expected,"00000000-0000-4000-8000-000000000003");
    assert.deepEqual(writes[2].edits,{brightness:82});
});

test("reopening after an uncertain save allows a new explicit edit without replaying the lost draft", async t => {
    const tab = {id:74,incognito:false,url:"https://example.test/",windowId:1,active:true};
    const writes = [];
    let projection = actualPreferenceProjection(7,{brightness:80});
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",projection,
    }));
    routeDocuments(browser,realEvaluate,async () => ({status:"inactive"}),undefined,async command => {
        writes.push(command);
        if (writes.length === 1) throw new Error("delivery unknown");
        projection = actualPreferenceProjection(8,command.edits);
        return {version:1,operationID:command.operationID,revision:8,scope:command.target.scope,
            incarnation:command.target.expected,fields:command.edits};
    });
    const page = connectedPort(connect,channel,{id:browser.runtime.id,tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    t.after(() => page.disconnect());
    for (const level of [81,82]) {
        const popup = await popupDOM(connect,() => globalThis.crypto.randomUUID());
        try {
            const doc = popup.window.document;
            await waitFor(() => doc.querySelector(".host")?.textContent === "example.test");
            assert.equal(writes.length,level - 81);
            const slider = doc.querySelector("#brightness");
            assert.equal(slider.value,"80");
            slider.value = String(level);
            slider.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
            const save = [...doc.querySelectorAll("button")].find(item => item.textContent === "Save to this host");
            await waitFor(() => !save.disabled);
            save.click();
            await waitFor(() => doc.querySelector(".message").textContent.includes(
                level === 81 ? "receipt is unresolved" : "receipt matched"));
        } finally {
            popup.popupPorts[0].disconnect();
            popup.window.close();
        }
    }
    assert.equal(writes.length,2);
    assert.notEqual(writes[0].operationID,writes[1].operationID);
    assert.deepEqual(clone(writes[1].edits),{brightness:82});
});

test("popup disconnect during stalled save readback cannot strand a live preview", async t => {
    const tab = {id:75,incognito:false,url:"https://example.test/",windowId:1,active:true};
    let projection = actualPreferenceProjection(7,{brightness:80});
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",projection,
    }));
    let resume;
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),
        undefined,async command => {
            projection = actualPreferenceProjection(8,command.edits);
            browser.tabs.query = () => new Promise(resolve => { resume = () => resolve([tab]); });
            return {version:1,operationID:command.operationID,revision:8,scope:command.target.scope,
                incarnation:command.target.expected,fields:command.edits};
        });
    const page = new PopupPort({id:browser.runtime.id,tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    const latest = () => page.sent.filter(item => item.type === "decision").at(-1);
    await waitFor(() => !!latest());
    const port = connectedPort(connect,popupChannel,{id:browser.runtime.id,url:browser.runtime.getURL("Generated/popup.html")});
    const client = createPopupClient(port);
    t.after(() => { resume?.(); client.close(); page.disconnect(); });
    const {binding} = (await client.request({action:"read"})).state;
    await client.request({action:"preview",binding,edits:{brightness:86}});
    await waitFor(() => latest()?.preview);
    const command = {version:1,operationID:sessionID,baseRevision:7,action:"edit",edits:{brightness:91},
        target:{scope:{kind:"host",host:binding.host},expected:binding.expectedHost}};
    const pending = client.request({action:"save",binding,destination:"host",command,edits:command.edits});
    await waitFor(() => !!resume);
    client.close();
    assert.equal((await pending).status,"unavailable");
    await waitFor(() => latest()?.resolved.appearance.brightness === 91);
    assert.equal(latest().preview,false);
});

test("committed global clear rejects stale and contradictory readbacks but accepts a later edit", async t => {
    const tab = {id:73,incognito:false,url:"https://example.test/",windowId:1,active:true};
    let revision = 7;
    let fields = {brightness:85};
    let writes = 0;
    const {browser,connect} = popupBrowser(tab,async (_application,message) => {
        const projection = actualPreferenceProjection(revision);
        projection.scopes[0].fields = fields;
        return {version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",projection};
    });
    routeDocuments(browser,realEvaluate,async () => ({status:"unknown"}),undefined,async command => {
        writes++;
        return {version:1,operationID:command.operationID,scope:command.target.scope,incarnation:"global",revision:8,fields:{}};
    });
    const page = connectedPort(connect,channel,{id:browser.runtime.id,tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    await new Promise(resolve => page.onMessage.addListener(message => {
        if (message.type === "invalidate") resolve();
    }));
    const port = connectedPort(connect,popupChannel,{id:browser.runtime.id,url:browser.runtime.getURL("Generated/popup.html")});
    const client = createPopupClient(port);
    t.after(() => { client.close(); page.disconnect(); });
    const {binding} = (await client.request({action:"read"})).state;
    const command = {version:1,operationID:sessionID,baseRevision:7,action:"edit",edits:{brightness:null},
        target:{scope:{kind:"global"},expected:"global"}};
    const save = edit => client.request({action:"save",binding,destination:"default",command:edit,edits:edit.edits});
    assert.equal((await save({...command,edits:{activation:"on"}})).status,"invalid");
    assert.equal(writes,0);
    const stale = await save(command);
    assert.equal(stale.status,"saved");
    assert.equal(stale.state,undefined);
    revision = 8;
    assert.equal((await save(command)).state,undefined);
    fields = {};
    assert.equal((await save(command)).state.revision,8);
    revision = 9;
    fields = {brightness:75};
    assert.equal((await save(command)).state.brightness,75);
    assert.equal(writes,1);
});

test("temporary activation survives a same-host worker recreation and stays private-context scoped", async () => {
    const storage = memoryStorage();
    const tabs = {query:async () => [
        {id:17,incognito:false,url:"https://example.test/one"},
        {id:18,incognito:true,url:"https://example.test/private"},
    ]};
    const first = createTemporaryActivationStore(storage,tabs,() => sessionID);
    await first.ready;
    assert.equal(first.available(),true);
    assert.equal(await first.set(17,false,"example.test",true),true);
    assert.equal(await first.set(18,true,"example.test",false),true);

    const recreated = createTemporaryActivationStore(storage,tabs,() => secondID);
    await recreated.ready;
    assert.equal(recreated.sessionID,sessionID);
    assert.equal(recreated.read(17,false,"example.test"),true);
    assert.equal(recreated.read(18,true,"example.test"),false);

    await recreated.observeLocation(17,"https://other.test/");
    await recreated.observeLocation(18,"https://other.test/");
    assert.equal(recreated.read(17,false,"example.test"),undefined);
    assert.equal(recreated.read(18,true,"example.test"),undefined);
});

test("temporary activation clears on close and a fresh browser session starts empty", async () => {
    const storage = memoryStorage();
    const tabs = {query:async () => [{id:5,incognito:false,url:"https://example.test/"}]};
    const first = createTemporaryActivationStore(storage,tabs,() => sessionID);
    await first.ready;
    await first.set(5,false,"example.test",false);
    assert.equal(first.read(5,false,"example.test"),false);
    await first.closeTab(5);
    assert.equal(first.read(5,false,"example.test"),undefined);

    const nextSession = createTemporaryActivationStore(memoryStorage(),tabs,() => secondID);
    await nextSession.ready;
    assert.equal(nextSession.sessionID,secondID);
    assert.equal(nextSession.read(5,false,"example.test"),undefined);
});

test("temporary activation fails closed when session storage cannot be read", async () => {
    const storage = {get:async () => { throw new Error("unavailable"); },set:async () => {}};
    const store = createTemporaryActivationStore(storage,{query:async () => []},() => sessionID);
    await store.ready;
    assert.equal(store.available(),false);
    assert.equal(store.sessionID,undefined);
    assert.equal(await store.set(1,false,"example.test",true),false);
});

test("temporary activation becomes unavailable before a failed storage removal finishes", async () => {
    const storage = memoryStorage();
    const store = createTemporaryActivationStore(storage,{query:async () => []},() => sessionID);
    await store.ready;
    let releaseRemove;
    storage.failOnNextSet();
    storage.remove = async () => new Promise(resolve => { releaseRemove = resolve; });
    try {
        const failedSet = store.set(26,false,"example.test",true);
        await waitFor(() => typeof releaseRemove === "function");
        assert.equal(store.available(),false);
        assert.equal(store.read(26,false,"example.test"),undefined);
        releaseRemove();
        assert.equal(await failedSet,false);
    } finally {
        releaseRemove?.();
    }
});

test("startup navigation observed during storage read fences an A to B to A override", async () => {
    const initial = {version:2,sessionID:sessionID,overrides:[{tab:29,privateBrowsing:false,host:"example.test",active:true}],invalidated:[]};
    let releaseRead;
    const storage = {
        get:() => new Promise(resolve => { releaseRead = () => resolve({"temporary-activation-v1":clone(initial)}); }),
        set:async () => {},remove:async () => {},
    };
    const store = createTemporaryActivationStore(storage,{query:async () => [{id:29,incognito:false,url:"https://example.test/"}]},() => secondID);
    await waitFor(() => typeof releaseRead === "function");
    await store.observeLocation(29,"https://other.test/");
    await store.observeLocation(29,"https://example.test/");
    releaseRead();
    await store.ready;
    assert.equal(store.read(29,false,"example.test"),undefined);
});

test("startup navigation during cleanup storage write cannot publish the sampled old override", async () => {
    const initial = {version:2,sessionID:sessionID,
        overrides:[{tab:29,privateBrowsing:false,host:"example.test",active:true}],
        invalidated:[{tab:88,privateBrowsing:false}]};
    let releaseCleanup;
    let cleanupStarted;
    const started = new Promise(resolve => { cleanupStarted = resolve; });
    let writes = 0;
    let stored = clone(initial);
    const storage = {
        get:async () => ({"temporary-activation-v1":clone(initial)}),
        set:async values => {
            writes++;
            if (writes === 1) {
                cleanupStarted();
                await new Promise(resolve => { releaseCleanup = resolve; });
            }
            stored = clone(values["temporary-activation-v1"]);
        },
        remove:async () => {},
    };
    const store = createTemporaryActivationStore(storage,{query:async () => [
        {id:29,incognito:false,url:"https://example.test/"},
    ]},() => secondID);
    await started;
    await store.observeLocation(29,"https://other.test/");
    await store.observeLocation(29,"safari-web-extension://extension.test/popup.html");
    releaseCleanup();
    await store.ready;
    assert.equal(store.read(29,false,"example.test"),undefined);
    assert.equal(stored.overrides.some(item => item.tab === 29),false);
});

test("startup closure during cleanup excludes the closed tab and keeps its sibling", async () => {
    const initial = {version:2,sessionID:sessionID,
        overrides:[
            {tab:29,privateBrowsing:false,host:"example.test",active:true},
            {tab:30,privateBrowsing:false,host:"sibling.test",active:false},
        ],invalidated:[{tab:88,privateBrowsing:false}]};
    let releaseCleanup;
    let markCleanupStarted;
    const cleanupStarted = new Promise(resolve => { markCleanupStarted = resolve; });
    let writes = 0;
    let stored = clone(initial);
    const storage = {
        get:async () => ({"temporary-activation-v1":clone(initial)}),
        set:async values => {
            writes++;
            if (writes === 1) {
                markCleanupStarted();
                await new Promise(resolve => { releaseCleanup = resolve; });
            }
            stored = clone(values["temporary-activation-v1"]);
        },
        remove:async () => {},
    };
    const store = createTemporaryActivationStore(storage,{query:async () => [
        {id:29,incognito:false,url:"https://example.test/"},
        {id:30,incognito:false,url:"https://sibling.test/"},
    ]},() => secondID);
    try {
        await cleanupStarted;
        await store.closeTab(29);
        releaseCleanup();
        await store.ready;
        assert.equal(store.read(29,false,"example.test"),undefined);
        assert.equal(store.read(30,false,"sibling.test"),false);
        assert.equal(stored.overrides.some(item => item.tab === 29),false);
        assert.equal(stored.overrides.some(item => item.tab === 30),true);
    } finally {
        releaseCleanup?.();
    }
});

test("startup same-host path changes preserve an override while non-website excursions clear it", async () => {
    async function startWith(observations) {
        const initial = {version:2,sessionID:sessionID,
            overrides:[{tab:30,privateBrowsing:false,host:"example.test",active:true}],invalidated:[]};
        let releaseRead;
        const storage = {get:() => new Promise(resolve => {
            releaseRead = () => resolve({"temporary-activation-v1":clone(initial)});
        }),set:async () => {},remove:async () => {}};
        const store = createTemporaryActivationStore(storage,{query:async () => [
            {id:30,incognito:false,url:"https://example.test/final"},
        ]},() => secondID);
        await waitFor(() => typeof releaseRead === "function");
        for (const url of observations) await store.observeLocation(30,url);
        releaseRead();
        await store.ready;
        return store.read(30,false,"example.test");
    }
    assert.equal(await startWith(["https://example.test/one","https://example.test/two"]),true);
    assert.equal(await startWith(["safari-web-extension://extension.test/popup.html"]),undefined);
});

test("temporary activation updates one private context identity at a time", async () => {
    const store = createTemporaryActivationStore(memoryStorage(),{query:async () => []},() => sessionID);
    await store.ready;
    assert.equal(await store.set(17,false,"example.test",true),true);
    assert.equal(await store.set(17,true,"example.test",false),true);
    assert.equal(store.read(17,false,"example.test"),true);
    assert.equal(store.read(17,true,"example.test"),false);
});

test("a failed cross-host cleanup cannot restore the old override after worker restart", async () => {
    const storage = memoryStorage();
    const atOldHost = {query:async () => [{id:27,incognito:false,url:"https://example.test/"}]};
    const first = createTemporaryActivationStore(storage,atOldHost,() => sessionID);
    await first.ready;
    assert.equal(await first.set(27,false,"example.test",true),true);

    storage.failOnNextSet(2);
    assert.equal(await first.observeLocation(27,"https://other.test/"),false);
    assert.equal(first.available(),false);
    const interrupted = storage.values["temporary-activation-v1"];
    assert.equal(interrupted.overrides[0].host,"example.test");
    assert.deepEqual(interrupted.invalidated,[{tab:27,privateBrowsing:false}]);

    const restarted = createTemporaryActivationStore(storage,atOldHost,() => secondID);
    await restarted.ready;
    assert.equal(restarted.available(),true);
    assert.equal(restarted.read(27,false,"example.test"),undefined);
    assert.deepEqual(storage.values["temporary-activation-v1"].overrides,[]);
});

test("a delayed host tombstone fences A to B to A reads immediately", async () => {
    const storage = memoryStorage();
    const tabs = {query:async () => [{id:28,incognito:false,url:"https://example.test/"}]};
    const store = createTemporaryActivationStore(storage,tabs,() => sessionID);
    await store.ready;
    await store.set(28,false,"example.test",true);
    const baseSet = storage.set.bind(storage);
    let releaseTombstone;
    storage.set = async next => {
        if (next["temporary-activation-v1"]?.invalidated?.length) {
            await new Promise(resolve => { releaseTombstone = resolve; });
        }
        return baseSet(next);
    };

    const invalidation = store.observeLocation(28,"https://other.test/");
    assert.equal(store.read(28,false,"example.test"),undefined);
    assert.equal(store.read(28,false,"other.test"),undefined);
    await waitFor(() => typeof releaseTombstone === "function");
    releaseTombstone();
    assert.equal(await invalidation,true);
    assert.equal(store.read(28,false,"example.test"),undefined);
});

test("host mismatch removal follows an entry replaced by a pending temporary write", async () => {
    const storage = memoryStorage();
    const store = createTemporaryActivationStore(storage,{query:async () => []},() => sessionID);
    await store.ready;
    await store.set(90,false,"a.example.test",true);
    const baseSet = storage.set.bind(storage);
    let releaseReplacement;
    let tombstoneWriteStarted = false;
    let replacementHeld = false;
    storage.set = async next => {
        const state = next["temporary-activation-v1"];
        if (state?.invalidated.some(item => item.tab === 90)) {
            tombstoneWriteStarted = true;
        } else if (!replacementHeld && state?.overrides.some(item => item.tab === 90 && item.active === false)) {
            replacementHeld = true;
            await new Promise(resolve => { releaseReplacement = resolve; });
        }
        return baseSet(next);
    };
    try {
        const replacement = store.set(90,false,"a.example.test",false);
        await waitFor(() => typeof releaseReplacement === "function");
        assert.equal(store.read(90,false,"b.example.test"),undefined);
        releaseReplacement();
        assert.equal(await replacement,true);
        await waitFor(() => tombstoneWriteStarted);
        await new Promise(resolve => setImmediate(resolve));
        assert.equal(store.read(90,false,"a.example.test"),undefined);
    } finally {
        releaseReplacement?.();
    }
});

test("host change observed during a pending first write fences a return to its old host", async () => {
    const storage = memoryStorage();
    const store = createTemporaryActivationStore(storage,{query:async () => []},() => sessionID);
    await store.ready;
    const baseSet = storage.set.bind(storage);
    let releaseFirstSet;
    let releaseTombstone;
    let tombstoneStarted;
    const tombstoneReady = new Promise(resolve => { tombstoneStarted = resolve; });
    storage.set = async next => {
        const state = next["temporary-activation-v1"];
        if (state?.invalidated.length && !releaseTombstone) {
            tombstoneStarted();
            await new Promise(resolve => { releaseTombstone = resolve; });
        } else if (state?.overrides.some(item => item.tab === 95) && !releaseFirstSet) {
            await new Promise(resolve => { releaseFirstSet = resolve; });
        }
        return baseSet(next);
    };
    try {
        const firstWrite = store.set(95,false,"a.example.test",true);
        await waitFor(() => typeof releaseFirstSet === "function");
        assert.equal(store.read(95,false,"b.example.test"),undefined);
        releaseFirstSet();
        await tombstoneReady;
        assert.equal(store.read(95,false,"a.example.test"),undefined);
        releaseTombstone();
        assert.equal(await firstWrite,true);
        await new Promise(resolve => setImmediate(resolve));
        assert.equal(store.read(95,false,"a.example.test"),undefined);
    } finally {
        releaseFirstSet?.();
        releaseTombstone?.();
    }
});

test("a host read during a tombstone fences a pending write for another host", async () => {
    const storage = memoryStorage();
    const store = createTemporaryActivationStore(storage,{query:async () => []},() => sessionID);
    await store.ready;
    await store.set(97,false,"a.example.test",true);
    const baseSet = storage.set.bind(storage);
    let releaseTombstone;
    let tombstoneStarted;
    const started = new Promise(resolve => { tombstoneStarted = resolve; });
    storage.set = async value => {
        const session = value["temporary-activation-v1"];
        if (session?.invalidated.length && !releaseTombstone) {
            tombstoneStarted();
            await new Promise(resolve => { releaseTombstone = resolve; });
        }
        return baseSet(value);
    };
    try {
        assert.equal(store.read(97,false,"b.example.test"),undefined);
        await started;
        const pendingB = store.set(97,false,"b.example.test",true);
        assert.equal(store.read(97,false,"c.example.test"),undefined);
        assert.equal(store.read(97,false,"b.example.test"),undefined);
        releaseTombstone();
        assert.equal(await pendingB,true);
        await new Promise(resolve => setImmediate(resolve));
        assert.equal(store.read(97,false,"b.example.test"),undefined);
    } finally {
        releaseTombstone?.();
    }
});

test("a same-host pending write remains valid while its prior cleanup fence is held", async () => {
    const storage = memoryStorage();
    const store = createTemporaryActivationStore(storage,{query:async () => []},() => sessionID);
    await store.ready;
    await store.set(98,false,"a.example.test",true);
    const baseSet = storage.set.bind(storage);
    let releaseTombstone;
    let markTombstone;
    const tombstoneStarted = new Promise(resolve => { markTombstone = resolve; });
    storage.set = async value => {
        if (value["temporary-activation-v1"]?.invalidated.length && !releaseTombstone) {
            markTombstone();
            await new Promise(resolve => { releaseTombstone = resolve; });
        }
        return baseSet(value);
    };
    try {
        assert.equal(store.read(98,false,"b.example.test"),undefined);
        await tombstoneStarted;
        const pendingB = store.set(98,false,"b.example.test",true);
        assert.equal(store.read(98,false,"b.example.test"),undefined);
        releaseTombstone();
        assert.equal(await pendingB,true);
        await new Promise(resolve => setImmediate(resolve));
        assert.equal(store.read(98,false,"b.example.test"),true);
    } finally {
        releaseTombstone?.();
    }
});

test("navigation fences a temporary set that has not reached storage yet", async () => {
    const storage = memoryStorage();
    const store = createTemporaryActivationStore(storage,{query:async () => []},() => sessionID);
    await store.ready;
    const baseSet = storage.set.bind(storage);
    let releaseSet;
    let releaseTombstone;
    storage.set = async next => {
        const state = next["temporary-activation-v1"];
        if (state?.overrides.some(item => item.tab === 33) && !releaseSet) {
            await new Promise(resolve => { releaseSet = resolve; });
        } else if (state?.invalidated?.some(item => item.tab === 33)) {
            await new Promise(resolve => { releaseTombstone = resolve; });
        }
        return baseSet(next);
    };
    const settingA = store.set(33,false,"example.test",true);
    await waitFor(() => typeof releaseSet === "function");
    const toB = store.observeLocation(33,"https://other.test/");
    const backToA = store.observeLocation(33,"https://example.test/");
    assert.equal(store.read(33,false,"example.test"),undefined);
    releaseSet();
    await waitFor(() => typeof releaseTombstone === "function");
    assert.equal(store.read(33,false,"example.test"),undefined);
    releaseTombstone();
    assert.equal(await settingA,true);
    assert.equal(await toB,true);
    assert.equal(await backToA,true);
    assert.equal(store.read(33,false,"example.test"),undefined);
});

test("an older unrelated storage write cannot release a newer host fence", async () => {
    const storage = memoryStorage();
    const store = createTemporaryActivationStore(storage,{query:async () => []},() => sessionID);
    await store.ready;
    await store.set(29,false,"example.test",true);
    const baseSet = storage.set.bind(storage);
    let releaseUnrelated;
    let releaseTombstone;
    let holdUnrelated = true;
    storage.set = async next => {
        const state = next["temporary-activation-v1"];
        if (holdUnrelated && state?.overrides.some(item => item.tab === 30)) {
            holdUnrelated = false;
            await new Promise(resolve => { releaseUnrelated = resolve; });
        } else if (state?.invalidated?.some(item => item.tab === 29)) {
            await new Promise(resolve => { releaseTombstone = resolve; });
        }
        return baseSet(next);
    };

    const unrelated = store.set(30,false,"other.test",false);
    await waitFor(() => typeof releaseUnrelated === "function");
    const invalidation = store.observeLocation(29,"https://other.test/");
    assert.equal(store.read(29,false,"example.test"),undefined);
    releaseUnrelated();
    await waitFor(() => typeof releaseTombstone === "function");
    assert.equal(store.read(29,false,"example.test"),undefined);
    releaseTombstone();
    assert.equal(await unrelated,true);
    assert.equal(await invalidation,true);
    assert.equal(store.read(29,false,"example.test"),undefined);
});

test("a second host invalidation releases its fence after the first removes the override", async () => {
    const storage = memoryStorage();
    const store = createTemporaryActivationStore(storage,{query:async () => []},() => sessionID);
    await store.ready;
    await store.set(31,false,"example.test",true);
    const baseSet = storage.set.bind(storage);
    let releaseUnrelated;
    let releaseFirstTombstone;
    let holdUnrelated = true;
    storage.set = async next => {
        const state = next["temporary-activation-v1"];
        if (holdUnrelated && state?.overrides.some(item => item.tab === 32)) {
            holdUnrelated = false;
            await new Promise(resolve => { releaseUnrelated = resolve; });
        } else if (state?.invalidated?.some(item => item.tab === 31) && !releaseFirstTombstone) {
            await new Promise(resolve => { releaseFirstTombstone = resolve; });
        }
        return baseSet(next);
    };

    const unrelated = store.set(32,false,"unrelated.test",false);
    await waitFor(() => typeof releaseUnrelated === "function");
    const toB = store.observeLocation(31,"https://other.test/");
    const toC = store.observeLocation(31,"https://third.test/");
    assert.equal(store.read(31,false,"example.test"),undefined);
    releaseUnrelated();
    await waitFor(() => typeof releaseFirstTombstone === "function");
    releaseFirstTombstone();
    assert.equal(await unrelated,true);
    assert.equal(await toB,true);
    assert.equal(await toC,true);
    assert.equal(await store.set(31,false,"fourth.test",true),true);
    assert.equal(store.read(31,false,"fourth.test"),true);
});

test("save receipts must match every edit, including an absent cleared field", async () => {
    const command = {
        version:1,
        operationID:sessionID,
        baseRevision:10,
        target:{scope:{kind:"host",host:"example.test"},expected:"00000000-0000-4000-8000-000000000003"},
        action:"edit",
        edits:{brightness:91,activation:null},
    };
    const receipt = {
        version:1,
        operationID:sessionID,
        revision:11,
        scope:{kind:"host",host:"example.test"},
        incarnation:"00000000-0000-4000-8000-000000000003",
        fields:{brightness:91,unrelated:true},
    };
    assert.equal(verifyCommittedReceipt(command,receipt),true);
    assert.equal((await commitDraft(command,async () => receipt)).status,"saved");

    for (const fields of [
        {brightness:92},
        {activation:null,brightness:91},
        {activation:null},
    ]) {
        assert.equal(verifyCommittedReceipt(command,{...receipt,fields}),false);
    }
    assert.equal(verifyCommittedReceipt(command,{...receipt,operationID:secondID}),false);
    assert.equal(verifyCommittedReceipt(command,{...receipt,scope:{kind:"global"}}),false);
    assert.equal(verifyCommittedReceipt(command,{...receipt,revision:10}),false);
    assert.equal(verifyCommittedReceipt(command,{...receipt,incarnation:"replacement"}),false);
    const createHost = {...command,target:{scope:{kind:"host",host:"example.test"},expected:null}};
    assert.equal(verifyCommittedReceipt(createHost,{...receipt,incarnation:createHost.operationID}),true);
    assert.equal(verifyCommittedReceipt(createHost,{...receipt,incarnation:"00000000-0000-4000-8000-000000000004"}),false);
    assert.equal(verifyCommittedReceipt(createHost,{...receipt,incarnation:"new-host"}),false);
    assert.equal((await commitDraft(command,async () => ({...receipt,fields:{brightness:91,activation:null}}))).status,"unverified");
    assert.equal((await commitDraft(command,async () => { throw new Error("offline"); })).status,"unavailable");
});

test("popup client ignores late replies and correlates each request", async () => {
    const port = new PopupPort();
    const client = createPopupClient(port,() => sessionID,1000);
    let firstSettled = false;
    const first = client.request({action:"read"}).then(result => { firstSettled = true; return result; });
    const firstID = port.sent[0].requestID;
    port.receive({type:"popupResponse",requestID:secondID,status:"ready"});
    await Promise.resolve();
    assert.equal(firstSettled,false);
    port.receive({type:"popupResponse",requestID:firstID,status:"ready"});
    assert.equal((await first).status,"ready");

    const ids = [secondID,"00000000-0000-4000-8000-000000000003"];
    const nextClient = createPopupClient(port,() => ids.shift(),1000);
    const next = nextClient.request({action:"read"});
    const nextID = port.sent.at(-1).requestID;
    port.receive({type:"popupResponse",requestID:firstID,status:"saved"});
    port.receive({type:"popupResponse",requestID:nextID,status:"ready"});
    assert.equal((await next).status,"ready");
    nextClient.close();
});

test("popup client resolves pending work as unavailable after disconnect", async () => {
    const port = new PopupPort();
    const client = createPopupClient(port,() => sessionID,1000);
    const pending = client.request({action:"read"});
    port.disconnect();
    assert.equal((await pending).status,"unavailable");
});

test("popup route delivers refreshing access status through the client", async () => {
    const tab = {id:8,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:preferenceProjection(),
    }));
    routeDocuments(browser,evaluate,async () => ({status:"refreshing"}));
    const port = connectedPort(connect,popupChannel,{
        id:browser.runtime.id,url:browser.runtime.getURL("Generated/popup.html"),
    });
    const client = createPopupClient(port,() => sessionID,1000);
    const response = await client.request({action:"read"});
    assert.equal(response.status,"ready");
    assert.equal(response.state?.access.status,"refreshing");
    client.close();
});

test("popup keeps readable settings when native access fails closed", async t => {
    const tab = {id:8,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const projection = {
        revision:7,paused:false,themes:[],scopes:[
            {scope:{kind:"global"},state:"present",incarnation:"global",fields:{}},
            {scope:{kind:"device"},state:"present",incarnation:"device",fields:{activation:"on"}},
            {scope:{kind:"host",host:"example.test"},state:"present",
                incarnation:"00000000-0000-4000-8000-000000000003",fields:{brightness:82}},
        ],
    };
    const {browser,connect} = popupBrowser(tab,async (_application,message) => {
        if (message.operation === "access") throw new Error("native access unavailable");
        assert.equal(message.operation,"readCommittedAppearance");
        return {
            version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
            projection,
        };
    });
    routeDocuments(browser,evaluate,createNativeAccessReader(browser.runtime,() => sessionID));

    const port = connectedPort(connect,popupChannel,{
        id:browser.runtime.id,url:browser.runtime.getURL("Generated/popup.html"),
    });
    const requestIDs = [secondID,"00000000-0000-4000-8000-000000000005"];
    const client = createPopupClient(port,() => requestIDs.shift());
    t.after(() => client.close());

    const response = await client.request({action:"read"});
    assert.equal(response.status,"ready");
    assert.equal(response.state?.access.status,"bridge-failure");
    assert.equal(response.state?.permission,"granted");
    assert.equal(response.state?.savedActivation,"follow-system");
    assert.equal(response.state?.revision,7);
    assert.equal(response.state?.expectedHost,"00000000-0000-4000-8000-000000000003");

    browser.permissions.contains = async () => false;
    const denied = await client.request({action:"read"});
    assert.equal(denied.status,"ready");
    assert.equal(denied.state?.permission,"denied");
    assert.equal(denied.state?.access.status,"bridge-failure");
    assert.equal(denied.state?.expectedHost,"00000000-0000-4000-8000-000000000003");
});

test("popup binding changes when receiver or saved revision changes", () => {
    const binding = {
        tab:4,profile:sessionID,session:secondID,permissionGeneration:2,selectionGeneration:3,
        lifecycleGeneration:4,revision:7,
        expectedHost:"host-incarnation",expectedDefault:"global",
        privateBrowsing:false,host:"example.test",url:"https://example.test/",
        document:"document-1",receiver:"receiver-1",navigation:9,
    };
    assert.equal(samePopupBinding(binding,{...binding}),true);
    assert.equal(samePopupBinding(binding,{...binding,receiver:"receiver-2"}),false);
    assert.equal(samePopupBinding(binding,{...binding,revision:8}),false);
    assert.equal(samePopupEditor(binding,{...binding,revision:8,expectedHost:"advanced"}),true);
    assert.equal(samePopupBinding(binding,{...binding,privateBrowsing:true}),false);
});

test("popup read rejects a same-URL result after a tab lifecycle changes during native lookup", async () => {
    const original = {id:9,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let activeTab = original;
    let finishRead;
    let markReadStarted;
    const readStarted = new Promise(resolve => { markReadStarted = resolve; });
    const {browser,connect} = popupBrowser(original,(_application,message) => {
        markReadStarted();
        return new Promise(resolve => { finishRead = () => resolve({
            version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
            projection:preferenceProjection(),
        }); });
    });
    browser.tabs.query = async () => [{...activeTab,active:true}];
    browser.tabs.get = async id => ({...activeTab,active:id === activeTab.id});
    routeDocuments(browser,evaluate,async () => ({status:"unknown"}));
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await readStarted;

    activeTab = {...original,url:"https://other.test/"};
    browser.tabs.onUpdated.emit(original.id,{url:activeTab.url});
    activeTab = original;
    browser.tabs.onUpdated.emit(original.id,{url:original.url});
    finishRead();
    await waitFor(() => popup.sent.length > 0);
    assert.equal(popup.sent[0].status,"unavailable");
    assert.equal(popup.sent[0].state,undefined);
});

test("popup read rejects a grant lookup completed after permission revocation", async () => {
    const tab = {id:10,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let resolveGrant;
    let markGrantStarted;
    let grantCalls = 0;
    const grantStarted = new Promise(resolve => { markGrantStarted = resolve; });
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:preferenceProjection(),
    }));
    browser.permissions.contains = () => {
        grantCalls++;
        if (grantCalls === 1) {
            markGrantStarted();
            return new Promise(resolve => { resolveGrant = resolve; });
        }
        return Promise.resolve(true);
    };
    routeDocuments(browser,evaluate,async () => ({status:"unknown"}));
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await grantStarted;
    browser.permissions.onRemoved.emit();
    resolveGrant(true);
    await waitFor(() => popup.sent.length > 0);
    assert.equal(popup.sent[0].status,"unavailable");
    assert.equal(popup.sent[0].state,undefined);
});

test("popup read rejects a final grant after focus moves to another window", async () => {
    const tab = {id:11,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let resolveGrant;
    let markGrantStarted;
    let grantCalls = 0;
    const grantStarted = new Promise(resolve => { markGrantStarted = resolve; });
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:preferenceProjection(),
    }));
    browser.permissions.contains = () => {
        grantCalls++;
        if (grantCalls === 2) {
            markGrantStarted();
            return new Promise(resolve => { resolveGrant = resolve; });
        }
        return Promise.resolve(true);
    };
    routeDocuments(browser,evaluate,async () => ({status:"unknown"}));
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await grantStarted;
    browser.windows.onFocusChanged.emit(9);
    resolveGrant(true);
    await waitFor(() => popup.sent.length > 0);
    assert.equal(popup.sent[0].status,"unavailable");
    assert.equal(popup.sent[0].state,undefined);
});

test("an unresolved save from editor A does not block editor B or duplicate A's write", async () => {
    const tabA = {id:41,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let activeTab = tabA;
    let revision = 7;
    let nativeReads = 0;
    const native = async (_application,message) => {
        nativeReads++;
        return ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:revision === 7 ? preferenceProjection() : {
            revision,paused:false,scopes:[
                {scope:{kind:"global"},state:"present",incarnation:"global",fields:{}},
                {scope:{kind:"device"},state:"present",incarnation:"device",fields:{paused:false}},
                {scope:{kind:"host",host:"example.test"},state:"present",incarnation:"00000000-0000-4000-8000-000000000005",fields:{brightness:92}},
            ],themes:[],
        },
        });
    };
    const {browser,connect} = popupBrowser(tabA,native);
    browser.tabs.query = async () => [{...activeTab,active:true}];
    browser.tabs.get = async id => ({...tabA,active:id === activeTab.id});
    const writes = [];
    const finish = new Map();
    const write = command => {
        writes.push(clone(command));
        return new Promise(resolve => { finish.set(command.operationID,() => {
            revision = command.baseRevision + 1;
            resolve({
                version:command.version,operationID:command.operationID,revision:command.baseRevision + 1,
                scope:command.target.scope,incarnation:command.operationID,
                fields:{brightness:command.edits.brightness},
            });
        }); });
    };
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,write);
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    const read = async requestID => {
        popup.receive({type:"popupRequest",requestID,action:"read"});
        await waitFor(() => popup.sent.some(message => message.requestID === requestID));
        const response = popup.sent.find(message => message.requestID === requestID);
        assert.equal(response.status,"ready",`popup read failed for tab ${activeTab.id}`);
        return response.state.binding;
    };
    await read(sessionID);
    const pageA = new PopupPort({id:"extension.test",tab:tabA,frameId:0,documentId:firstDocumentID,url:tabA.url});
    pageA.name = channel;
    connect.emit(pageA);
    const bindingA = await read("00000000-0000-4000-8000-000000000007");
    const commandA = {version:1,operationID:secondID,baseRevision:7,target:{scope:{kind:"host",host:"example.test"},expected:null},action:"edit",edits:{brightness:91}};
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000003",action:"save",binding:bindingA,destination:"host",edits:{brightness:91},command:commandA});
    await waitFor(() => writes.length === 1 && finish.has(commandA.operationID));
    const retryAID = "00000000-0000-4000-8000-000000000011";
    popup.receive({type:"popupRequest",requestID:retryAID,action:"save",binding:bindingA,
        destination:"host",edits:commandA.edits,command:commandA});
    const readsBeforeRetry = nativeReads;
    await waitFor(() => nativeReads > readsBeforeRetry);

    browser.permissions.onRemoved.emit();
    browser.permissions.onAdded.emit();
    const bindingB = await read("00000000-0000-4000-8000-000000000004");
    const commandB = {...commandA,operationID:"00000000-0000-4000-8000-000000000005",edits:{brightness:92}};
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000006",action:"save",binding:bindingB,destination:"host",edits:{brightness:92},command:commandB});
    await waitFor(() => writes.length === 2 && finish.has(commandB.operationID));
    assert.equal(writes.length,2);
    assert.equal(writes[0].operationID,commandA.operationID);

    finish.get(commandA.operationID)();
    await waitFor(() => popup.sent.some(message => message.requestID === retryAID && message.status === "saved"));
    const commandC = {...commandB,operationID:"00000000-0000-4000-8000-000000000012",edits:{brightness:93}};
    const requestC = "00000000-0000-4000-8000-000000000013";
    popup.receive({type:"popupRequest",requestID:requestC,action:"save",binding:bindingB,
        destination:"host",edits:commandC.edits,command:commandC});
    await waitFor(() => popup.sent.some(message => message.requestID === requestC));
    assert.equal(popup.sent.find(message => message.requestID === requestC).status,"unavailable");
    assert.equal(writes.length,2);
    finish.get(commandB.operationID)();
    await waitFor(() => popup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000006" &&
        message.status === "saved"));
    const retryBID = "00000000-0000-4000-8000-000000000014";
    popup.receive({type:"popupRequest",requestID:retryBID,action:"save",binding:bindingB,
        destination:"host",edits:commandB.edits,command:commandB});
    await waitFor(() => popup.sent.some(message => message.requestID === retryBID));
    assert.equal(popup.sent.find(message => message.requestID === retryBID).status,"saved");
    assert.equal(popup.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000006").status,"saved");
    assert.equal(writes.filter(command => command.operationID === commandB.operationID).length,1);
    assert.equal(writes.filter(command => command.operationID === commandA.operationID).length,1);
    popup.disconnect();
});

test("a failed save reply reports the current editor after a binding change", async () => {
    const tab = {id:48,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let rejectWrite;
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:preferenceProjection(),
    }));
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        () => new Promise((_resolve,reject) => { rejectWrite = reject; }));
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    const read = async requestID => {
        popup.receive({type:"popupRequest",requestID,action:"read"});
        await waitFor(() => popup.sent.some(message => message.requestID === requestID));
        return popup.sent.find(message => message.requestID === requestID).state;
    };
    const stateA = await read("00000000-0000-4000-8000-000000000015");
    const command = {version:1,operationID:"00000000-0000-4000-8000-000000000016",
        baseRevision:stateA.revision,target:{scope:{kind:"host",host:stateA.binding.host},expected:stateA.expectedHost},
        action:"edit",edits:{brightness:91}};
    const saveID = "00000000-0000-4000-8000-000000000017";
    popup.receive({type:"popupRequest",requestID:saveID,action:"save",binding:stateA.binding,
        destination:"host",edits:command.edits,command});
    await waitFor(() => typeof rejectWrite === "function");
    browser.permissions.onRemoved.emit();
    browser.permissions.onAdded.emit();
    const stateB = await read("00000000-0000-4000-8000-000000000018");
    rejectWrite(new Error("write unavailable"));
    await waitFor(() => popup.sent.some(message => message.requestID === saveID));
    const reply = popup.sent.find(message => message.requestID === saveID);
    assert.equal(reply.status,"unavailable");
    assert.equal(reply.state?.binding.permissionGeneration,stateB.binding.permissionGeneration);
    popup.disconnect();
});

test("a lost response after verified save retries the same operation without another write", async () => {
    const tab = {id:43,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let revision = 7;
    let failNextRead = false;
    const native = async (_application,message) => {
        if (failNextRead) { failNextRead = false; throw new Error("transient read failure"); }
        return ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:revision === 7 ? preferenceProjection() : {
            revision,paused:false,scopes:[
                {scope:{kind:"global"},state:"present",incarnation:"global",fields:{}},
                {scope:{kind:"device"},state:"present",incarnation:"device",fields:{paused:false}},
                {scope:{kind:"host",host:"example.test"},state:"present",incarnation:"00000000-0000-4000-8000-000000000011",fields:{brightness:91}},
            ],themes:[],
        },
        });
    };
    const {browser,connect} = popupBrowser(tab,native);
    let writes = 0;
    const write = async command => {
        writes++;
        revision = command.baseRevision + 1;
        return {version:command.version,operationID:command.operationID,revision,scope:command.target.scope,
            incarnation:"00000000-0000-4000-8000-000000000011",fields:{brightness:91}};
    };
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,write);
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await waitFor(() => popup.sent.length === 1);
    const binding = popup.sent[0].state.binding;
    const command = {version:1,operationID:"00000000-0000-4000-8000-000000000011",baseRevision:7,
        target:{scope:{kind:"host",host:"example.test"},expected:null},action:"edit",edits:{brightness:91}};
    const post = popup.postMessage.bind(popup);
    let dropped = false;
    popup.postMessage = message => {
        if (message.status === "saved" && !dropped) { dropped = true; return; }
        post(message);
    };
    failNextRead = true;
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000012",action:"save",binding,destination:"host",edits:command.edits,command});
    await waitFor(() => popup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000012"));
    assert.equal(popup.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000012").status,"unavailable");
    assert.equal(writes,0);
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000014",action:"save",binding,destination:"host",edits:command.edits,command});
    await waitFor(() => dropped);
    assert.equal(writes,1);
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000013",action:"save",binding,destination:"host",edits:command.edits,command});
    await waitFor(() => popup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000013"));
    assert.equal(popup.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000013").status,"saved");
    assert.equal(writes,1);
    popup.disconnect();
});

test("a replacement popup port recovers its live page's committed save receipt", async () => {
    const tab = {id:44,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let projection = actualPreferenceProjection(7,{useMyTheme:true,brightness:100});
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",projection:clone(projection),
    }));
    const writes = [];
    let releaseWrite;
    let markWriteStarted;
    const writeStarted = new Promise(resolve => { markWriteStarted = resolve; });
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        command => new Promise(resolve => {
            writes.push(clone(command));
            markWriteStarted();
            releaseWrite = () => {
                projection = actualPreferenceProjection(command.baseRevision + 1,{useMyTheme:true,...command.edits});
                resolve({version:command.version,operationID:command.operationID,revision:command.baseRevision + 1,
                    scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",
                    fields:{useMyTheme:true,...command.edits}});
            };
        }));
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    const popupURL = browser.runtime.getURL("Generated/popup.html");
    const firstPopup = new PopupPort({id:"extension.test",url:popupURL});
    connect.emit(firstPopup);
    let retryPopup;
    try {
        const firstReadID = "00000000-0000-4000-8000-000000000021";
        firstPopup.receive({type:"popupRequest",requestID:firstReadID,action:"read"});
        await waitFor(() => firstPopup.sent.some(message => message.requestID === firstReadID && message.status === "ready"));
        const firstState = firstPopup.sent.find(message => message.requestID === firstReadID).state;
        const command = {version:1,operationID:"00000000-0000-4000-8000-000000000022",baseRevision:firstState.revision,
            target:{scope:{kind:"host",host:firstState.binding.host},expected:firstState.expectedHost},
            action:"edit",edits:{brightness:91}};
        firstPopup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000027",action:"preview",
            binding:firstState.binding,edits:command.edits});
        await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true &&
            message.resolved.appearance.brightness === 91));
        const firstPreview = page.sent.filter(message => message.type === "decision" && message.preview === true &&
            message.resolved.appearance.brightness === 91).at(-1);
        firstPopup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000023",action:"save",
            binding:firstState.binding,destination:"host",edits:command.edits,command});
        await writeStarted;
        firstPopup.disconnect();
        releaseWrite();
        releaseWrite = undefined;

        retryPopup = new PopupPort({id:"extension.test",url:popupURL});
        connect.emit(retryPopup);
        const readID = "00000000-0000-4000-8000-000000000024";
        retryPopup.receive({type:"popupRequest",requestID:readID,action:"read"});
        await waitFor(() => retryPopup.sent.some(message => message.requestID === readID && message.status === "ready"));
        const retryState = retryPopup.sent.find(message => message.requestID === readID).state;
        assert.equal(retryState.revision,8);
        assert.equal(samePopupEditor(firstState.binding,retryState.binding),true);
        const previewID = "00000000-0000-4000-8000-000000000025";
        retryPopup.receive({type:"popupRequest",requestID:previewID,action:"preview",binding:retryState.binding,edits:{brightness:84}});
        await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true &&
            message.resolved.appearance.brightness === 84));
        const newerPreview = page.sent.filter(message => message.type === "decision" && message.preview === true &&
            message.resolved.appearance.brightness === 84).at(-1);
        assert.notEqual(newerPreview.editor,firstPreview.editor);

        const retryID = "00000000-0000-4000-8000-000000000026";
        const retryRequest = {type:"popupRequest",requestID:retryID,action:"save",binding:retryState.binding,
            destination:"host",edits:command.edits,command};
        assert.equal(retryRequest.command.operationID,command.operationID);
        assert.deepEqual(retryRequest.command,command);
        retryPopup.receive(retryRequest);
        await waitFor(() => retryPopup.sent.some(message => message.requestID === retryID));
        const receipt = retryPopup.sent.find(message => message.requestID === retryID);
        assert.equal(receipt.status,"saved");
        assert.equal(receipt.state?.revision,8);
        assert.equal(receipt.state?.previewActive,true);
        assert.equal(writes.length,1);
        assert.deepEqual(writes[0],command);
        assert.equal(firstPopup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000023" &&
            message.status === "saved"),false);
        await waitFor(() => page.sent.filter(message => message.type === "decision").at(-1)?.preview === true &&
            page.sent.filter(message => message.type === "decision").at(-1)?.resolved.appearance.brightness === 84);
    } finally {
        releaseWrite?.();
        if (!firstPopup.closed) firstPopup.disconnect();
        if (retryPopup && !retryPopup.closed) retryPopup.disconnect();
        if (!page.closed) page.disconnect();
    }
});

test("a page keeps one completed receipt beside pending saves and rejects an evicted replay", async () => {
    const tab = {id:45,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let projection = actualPreferenceProjection(7,{useMyTheme:true,brightness:100});
    const writes = [];
    const finishWrite = new Map();
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",projection:clone(projection),
    }));
    const originalContains = browser.permissions.contains.bind(browser.permissions);
    let holdFinalGrant = false;
    let permissionCalls = 0;
    let markFinalGrantStarted;
    const finalGrantStarted = new Promise(resolve => { markFinalGrantStarted = resolve; });
    let releaseFinalGrant;
    browser.permissions.contains = async query => {
        if (holdFinalGrant && ++permissionCalls === 2) {
            await new Promise(resolve => { releaseFinalGrant = resolve; markFinalGrantStarted(); });
            return true;
        }
        return originalContains(query);
    };
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        command => new Promise(resolve => {
            writes.push(clone(command));
            let completed = false;
            finishWrite.set(command.operationID,() => {
                if (completed) return;
                completed = true;
                const revision = command.baseRevision + 1;
                projection = actualPreferenceProjection(revision,{useMyTheme:true,...command.edits});
                resolve({version:command.version,operationID:command.operationID,revision,
                    scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",
                    fields:{useMyTheme:true,...command.edits}});
            });
        }));
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    const popupURL = browser.runtime.getURL("Generated/popup.html");
    const firstPopup = new PopupPort({id:"extension.test",url:popupURL});
    connect.emit(firstPopup);
    const secondPopup = new PopupPort({id:"extension.test",url:popupURL});
    const thirdPopup = new PopupPort({id:"extension.test",url:popupURL});
    const read = async (port,requestID) => {
        port.receive({type:"popupRequest",requestID,action:"read"});
        await waitFor(() => port.sent.some(message => message.requestID === requestID && message.status === "ready"));
        return port.sent.find(message => message.requestID === requestID).state;
    };
    const sendSave = (port,requestID,binding,command) => port.receive({type:"popupRequest",requestID,action:"save",
        binding,destination:"host",edits:command.edits,command});
    try {
        const firstState = await read(firstPopup,"00000000-0000-4000-8000-000000000041");
        const commandA = {version:1,operationID:"00000000-0000-4000-8000-000000000042",
            baseRevision:firstState.revision,target:{scope:{kind:"host",host:firstState.binding.host},expected:firstState.expectedHost},
            action:"edit",edits:{brightness:91}};
        sendSave(firstPopup,"00000000-0000-4000-8000-000000000043",firstState.binding,commandA);
        await waitFor(() => writes.length === 1 && finishWrite.has(commandA.operationID));
        finishWrite.get(commandA.operationID)();
        await waitFor(() => firstPopup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000043" &&
            message.status === "saved"));
        await waitFor(() => page.sent.filter(message => message.type === "decision").at(-1)?.resolved.appearance.brightness === 91);
        firstPopup.disconnect();

        connect.emit(secondPopup);
        const secondState = await read(secondPopup,"00000000-0000-4000-8000-000000000044");
        assert.equal(samePopupEditor(firstState.binding,secondState.binding),true);
        sendSave(secondPopup,"00000000-0000-4000-8000-000000000045",secondState.binding,commandA);
        await waitFor(() => secondPopup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000045"));
        assert.equal(secondPopup.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000045").status,"saved");
        assert.equal(writes.length,1);

        const commandB = {...commandA,operationID:"00000000-0000-4000-8000-000000000046",
            baseRevision:secondState.revision,edits:{brightness:92}};
        sendSave(secondPopup,"00000000-0000-4000-8000-000000000047",secondState.binding,commandB);
        await waitFor(() => writes.length === 2 && finishWrite.has(commandB.operationID));
        connect.emit(thirdPopup);
        const thirdState = await read(thirdPopup,"00000000-0000-4000-8000-000000000048");
        assert.equal(samePopupEditor(secondState.binding,thirdState.binding),true);
        holdFinalGrant = true;
        permissionCalls = 0;
        sendSave(thirdPopup,"00000000-0000-4000-8000-000000000049",thirdState.binding,commandB);
        await finalGrantStarted;
        assert.equal(thirdPopup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000049"),false);
        assert.equal(writes.length,2);

        releaseFinalGrant();
        // Let the current state read reach the saved operation before settling its writer.
        await new Promise(resolve => setImmediate(resolve));
        assert.equal(thirdPopup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000049"),false);
        finishWrite.get(commandB.operationID)();
        await waitFor(() => thirdPopup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000049"));
        const pendingRetry = thirdPopup.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000049");
        assert.equal(pendingRetry.status,"saved",JSON.stringify(pendingRetry));
        await waitFor(() => secondPopup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000047" &&
            message.status === "saved"));
        await waitFor(() => page.sent.filter(message => message.type === "decision").at(-1)?.resolved.appearance.brightness === 92);
        assert.deepEqual(writes[0],commandA);
        assert.deepEqual(writes[1],commandB);

        const currentState = await read(thirdPopup,"00000000-0000-4000-8000-000000000055");
        assert.equal(currentState.revision,9);
        sendSave(thirdPopup,"00000000-0000-4000-8000-000000000056",currentState.binding,commandB);
        await waitFor(() => thirdPopup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000056"));
        assert.equal(thirdPopup.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000056").status,"saved");
        assert.equal(writes.length,2);

        const beforePermissionChange = page.sent.filter(message => message.type === "decision").length;
        browser.permissions.onRemoved.emit();
        browser.permissions.onAdded.emit();
        await waitFor(() => page.sent.filter(message => message.type === "decision").length > beforePermissionChange);
        const changedPermissionState = await read(thirdPopup,"00000000-0000-4000-8000-000000000053");
        assert.equal(samePopupEditor(secondState.binding,changedPermissionState.binding),false);
        sendSave(thirdPopup,"00000000-0000-4000-8000-000000000054",changedPermissionState.binding,commandB);
        await waitFor(() => thirdPopup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000054"));
        assert.equal(thirdPopup.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000054").status,"unavailable");
        assert.equal(writes.length,2);

        projection = actualPreferenceProjection(7,{useMyTheme:true,brightness:100});
        const staleState = await read(thirdPopup,"00000000-0000-4000-8000-000000000050");
        assert.equal(staleState.revision,7);
        sendSave(thirdPopup,"00000000-0000-4000-8000-000000000051",staleState.binding,commandA);
        await waitFor(() => thirdPopup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000051") ||
            writes.length > 2);
        assert.equal(writes.length,2);
        assert.equal(thirdPopup.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000051").status,"invalid");
        assert.equal(writes.length,2);
    } finally {
        releaseFinalGrant?.();
        for (const finish of finishWrite.values()) finish();
        for (const popup of [firstPopup,secondPopup,thirdPopup]) if (!popup.closed) popup.disconnect();
        if (!page.closed) page.disconnect();
    }
});

test("popup read fails closed if the active tab changes while native data is pending", async () => {
    const tabOne = {id:1,incognito:false,url:"https://example.test/",windowId:3,active:true};
    const tabTwo = {id:2,incognito:false,url:"https://other.test/",windowId:3,active:true};
    let activeTab = tabOne;
    let resolveNative;
    let markReadStarted;
    const readStarted = new Promise(resolve => { markReadStarted = resolve; });
    const {browser,connect} = popupBrowser(tabOne,(_application,message) => {
        markReadStarted();
        return new Promise(resolve => { resolveNative = () => resolve({
            version:1,
            requestID:message.requestID,
            operation:"readCommittedAppearance",
            status:"success",
            projection:preferenceProjection(),
        }); });
    });
    browser.tabs.query = async () => [{...activeTab,active:true}];
    browser.tabs.get = async id => {
        const tab = id === activeTab.id ? activeTab : tabOne;
        return {...tab,active:id === activeTab.id};
    };
    routeDocuments(browser,evaluate,async () => ({status:"unknown"}));

    const port = new PopupPort({
        id:"extension.test",
        url:browser.runtime.getURL("Generated/popup.html"),
    });
    connect.emit(port);
    port.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await readStarted;
    activeTab = tabTwo;
    resolveNative();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(port.sent.length,1);
    assert.equal(port.sent[0].requestID,sessionID);
    assert.equal(port.sent[0].status,"unavailable");
});

test("popup status binds saved data to the current active tab", async () => {
    const tab = {id:7,incognito:false,url:"https://example.test/path",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,
        requestID:message.requestID,
        operation:"readCommittedAppearance",
        status:"success",
        projection:preferenceProjection(),
    }));
    routeDocuments(browser,evaluate,async () => ({status:"unknown"}));
    const port = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(port);
    port.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(port.sent[0].status,"ready");
    assert.equal(port.sent[0].state.binding.tab,7);
    assert.equal(port.sent[0].state.binding.host,"example.test");
    assert.equal(port.sent[0].state.binding.receiver,null);
    assert.equal(port.sent[0].state.access.status,"unknown");
});

test("without a Safari document ID the popup still reports Pause but cannot edit the page", async () => {
    const tab = {id:7,incognito:false,url:"https://example.test/path",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",
        status:"success",projection:preferenceProjection(),
    }));
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),
        undefined,async () => assert.fail("no write without a receiver"));
    const page = connectedPort(connect,channel,{id:browser.runtime.id,tab,frameId:0,url:tab.url});
    assert.equal(page.closed,true);
    const popup = new PopupPort({id:browser.runtime.id,url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await new Promise(resolve => setImmediate(resolve));
    const {status,state} = popup.sent[0];
    assert.equal(status,"ready");
    assert.equal(state.paused,false);
    assert.equal(state.binding.document,null);
    assert.equal(state.binding.receiver,null);
    assert.equal(state.saveAvailable,false);
    assert.equal(state.previewAvailable,false);
});

test("popup route rejects a sender outside the packaged extension", () => {
    const tab = {id:7,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async () => { throw new Error("unexpected native read"); });
    routeDocuments(browser,evaluate,async () => ({status:"unknown"}));
    const port = new PopupPort({id:"other-extension",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(port);
    assert.equal(port.closed,true);
});

test("website permission removal retires a preview before permission returns", async () => {
    const tab = {id:8,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,
        requestID:message.requestID,
        operation:"readCommittedAppearance",
        status:"success",
        projection:preferenceProjection(),
    }));
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}));
    const page = new PopupPort({
        id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url,
    });
    page.name = channel;
    connect.emit(page);
    await waitFor(() => page.sent.some(message => message.type === "decision"));

    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await waitFor(() => popup.sent.length > 0);
    const state = popup.sent[0].state;
    assert.equal(state.previewAvailable,true);
    popup.receive({
        type:"popupRequest",requestID:secondID,action:"preview",binding:state.binding,
        edits:{brightness:91},
    });
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true));
    popup.receive({
        type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000009",action:"preview",
        binding:state.binding,edits:{brightness:91,activation:"off"},
    });
    await waitFor(() => popup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000009"));
    assert.equal(popup.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000009").status,"invalid");
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).preview,true);

    const priorDecisions = page.sent.filter(message => message.type === "decision").length;
    browser.permissions.onRemoved.emit();
    browser.permissions.onAdded.emit();
    await waitFor(() => page.sent.filter(message => message.type === "decision").length > priorDecisions);
    const latest = page.sent.filter(message => message.type === "decision").at(-1);
    assert.equal(latest.preview,false);
    popup.disconnect();
});

test("permission addition alone retires an existing preview", async () => {
    const tab = {id:84,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:preferenceProjection(),
    }));
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}));
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    await waitFor(() => page.sent.some(message => message.type === "decision"));
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await waitFor(() => popup.sent.length > 0);
    popup.receive({type:"popupRequest",requestID:secondID,action:"preview",binding:popup.sent[0].state.binding,edits:{brightness:91}});
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true));
    const before = page.sent.filter(message => message.type === "decision").length;
    browser.permissions.onAdded.emit();
    await waitFor(() => page.sent.filter(message => message.type === "decision").length > before);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).preview,false);
    popup.disconnect();
});

test("load completion retires a preview whose editor binding advanced", async () => {
    const tab = {id:85,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:preferenceProjection(),
    }));
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}));
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    await waitFor(() => page.sent.some(message => message.type === "decision"));
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await waitFor(() => popup.sent.length > 0);
    popup.receive({type:"popupRequest",requestID:secondID,action:"preview",binding:popup.sent[0].state.binding,edits:{brightness:91}});
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true));
    const before = page.sent.filter(message => message.type === "decision").length;
    browser.tabs.onUpdated.emit(tab.id,{status:"complete"});
    await waitFor(() => page.sent.filter(message => message.type === "decision").length > before);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).preview,false);
    popup.disconnect();
});

test("revision-only refresh keeps preview edits and rebases them on saved settings", async () => {
    const tab = {id:88,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let revision = 7;
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:{...preferenceProjection(),revision},
    }));
    const render = input => input.op === "render"
        ? {revision:input.saved.revision,quarantined:[],activation:"follow-system",
            appearance:{brightness:input.draft?.edits?.brightness ?? 100},sources:{}}
        : evaluate(input);
    routeDocuments(browser,render,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}));
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    await waitFor(() => page.sent.some(message => message.type === "decision"));
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await waitFor(() => popup.sent.length > 0);
    popup.receive({type:"popupRequest",requestID:secondID,action:"preview",binding:popup.sent[0].state.binding,edits:{brightness:91}});
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true));
    revision = 8;
    page.receive({type:"refresh"});
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.resolved.revision === 8));
    const latest = page.sent.filter(message => message.type === "decision").at(-1);
    assert.equal(latest.preview,true);
    assert.equal(latest.resolved.appearance.brightness,91);
    popup.disconnect();
});

test("verified save retires only the preview instance admitted with its command", async () => {
    const tab = {id:91,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let currentProjection = actualPreferenceProjection(7,{useMyTheme:true});
    let finishWrite;
    let markWriteStarted;
    const writeStarted = new Promise(resolve => { markWriteStarted = resolve; });
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:clone(currentProjection),
    }));
    const write = command => new Promise(resolve => {
        finishWrite = () => {
            currentProjection = actualPreferenceProjection(command.baseRevision + 1,{useMyTheme:true,...command.edits});
            resolve({version:command.version,operationID:command.operationID,revision:command.baseRevision + 1,
                scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",
                fields:{useMyTheme:true,...command.edits}});
        };
        markWriteStarted();
    });
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,write);
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
    const brightness = document.querySelector("#brightness");
    const setBrightness = value => {
        brightness.value = String(value);
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
    };
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    setBrightness(91);
    await waitFor(() => button("Preview").disabled === false && button("Save to this host").disabled === false);
    button("Preview").click();
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true &&
        message.resolved.appearance.brightness === 91));
    const initialState = popup.popupPorts[0].peer.sent.find(message => message.type === "popupResponse" && message.status === "ready").state;
    button("Save to this host").click();
    await writeStarted;
    const previewRequestID = "00000000-0000-4000-8000-000000000092";
    popup.popupPorts[0].postMessage({type:"popupRequest",requestID:previewRequestID,action:"preview",
        binding:initialState.binding,edits:{brightness:84}});
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true &&
        message.resolved.appearance.brightness === 84));
    await waitFor(() => button("Retry save to this host")?.disabled === false);
    button("Retry save to this host").click();
    finishWrite();
    await waitFor(() => popup.popupPorts[0].peer.sent.some(message => message.type === "popupResponse" &&
        message.status === "saved" && message.state?.previewActive === true));
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).preview,true);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).resolved.appearance.brightness,84);
    popup.window.close();
});

test("save from another popup port cannot retire the preview owner", async () => {
    const tab = {id:92,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let projection = actualPreferenceProjection(7,{useMyTheme:true});
    let resolveWrite;
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",projection:clone(projection),
    }));
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        command => new Promise(resolve => {
            resolveWrite = () => {
                projection = actualPreferenceProjection(command.baseRevision + 1,{useMyTheme:true,...command.edits});
                resolve({version:command.version,operationID:command.operationID,
                    revision:command.baseRevision + 1,scope:command.target.scope,
                    incarnation:"00000000-0000-4000-8000-000000000003",fields:{useMyTheme:true,...command.edits}});
            };
        }));
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    await waitFor(() => page.sent.some(message => message.type === "decision"));
    const popupA = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    const popupB = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popupA);
    connect.emit(popupB);
    const readA = "00000000-0000-4000-8000-000000000093";
    const readB = "00000000-0000-4000-8000-000000000094";
    popupA.receive({type:"popupRequest",requestID:readA,action:"read"});
    popupB.receive({type:"popupRequest",requestID:readB,action:"read"});
    await waitFor(() => popupA.sent.some(message => message.requestID === readA && message.status === "ready") &&
        popupB.sent.some(message => message.requestID === readB && message.status === "ready"));
    const stateA = popupA.sent.find(message => message.requestID === readA).state;
    const stateB = popupB.sent.find(message => message.requestID === readB).state;
    const previewID = "00000000-0000-4000-8000-000000000095";
    popupB.receive({type:"popupRequest",requestID:previewID,action:"preview",binding:stateB.binding,edits:{brightness:84}});
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true &&
        message.resolved.appearance.brightness === 84));
    const operationID = "00000000-0000-4000-8000-000000000096";
    const saveID = "00000000-0000-4000-8000-000000000097";
    popupA.receive({type:"popupRequest",requestID:saveID,action:"save",binding:stateA.binding,destination:"host",edits:{brightness:91},
        command:{version:1,operationID,baseRevision:stateA.revision,
            target:{scope:{kind:"host",host:stateA.binding.host},expected:stateA.expectedHost},action:"edit",edits:{brightness:91}}});
    await waitFor(() => typeof resolveWrite === "function");
    resolveWrite();
    await waitFor(() => popupA.sent.some(message => message.requestID === saveID && message.status === "saved"));
    assert.equal(popupA.sent.find(message => message.requestID === saveID).state.previewActive,true);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).preview,true);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).resolved.appearance.brightness,84);
    const refreshAID = "00000000-0000-4000-8000-000000000100";
    const refreshBID = "00000000-0000-4000-8000-000000000101";
    popupA.receive({type:"popupRequest",requestID:refreshAID,action:"read"});
    popupB.receive({type:"popupRequest",requestID:refreshBID,action:"read"});
    await waitFor(() => popupA.sent.some(message => message.requestID === refreshAID && message.status === "ready") &&
        popupB.sent.some(message => message.requestID === refreshBID && message.status === "ready"));
    const currentA = popupA.sent.find(message => message.requestID === refreshAID).state;
    const currentB = popupB.sent.find(message => message.requestID === refreshBID).state;
    const discardBID = "00000000-0000-4000-8000-000000000098";
    popupA.receive({type:"popupRequest",requestID:discardBID,action:"discard",binding:currentA.binding});
    await waitFor(() => popupA.sent.some(message => message.requestID === discardBID));
    const discardB = popupA.sent.find(message => message.requestID === discardBID);
    assert.equal(discardB.status,"ready");
    assert.equal(discardB.state.previewActive,true);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).preview,true);
    const discardOwnerID = "00000000-0000-4000-8000-000000000099";
    popupB.receive({type:"popupRequest",requestID:discardOwnerID,action:"discard",binding:currentB.binding});
    await waitFor(() => popupB.sent.some(message => message.requestID === discardOwnerID));
    assert.equal(popupB.sent.find(message => message.requestID === discardOwnerID).state.previewActive,false);
    await waitFor(() => page.sent.filter(message => message.type === "decision").at(-1)?.preview === false);
    popupA.disconnect();
    popupB.disconnect();
});

test("an older save without a preview cannot retire a newer binding preview", async () => {
    const tab = {id:94,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let projection = actualPreferenceProjection(7,{useMyTheme:true});
    const writes = new Map();
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",projection:clone(projection),
    }));
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        command => new Promise(resolve => {
            writes.set(command.operationID,() => {
                projection = actualPreferenceProjection(command.baseRevision + 1,{useMyTheme:true,...command.edits});
                resolve({version:command.version,operationID:command.operationID,
                    revision:command.baseRevision + 1,scope:command.target.scope,
                    incarnation:"00000000-0000-4000-8000-000000000003",
                    fields:{useMyTheme:true,...command.edits}});
            });
        }));
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    await waitFor(() => page.sent.some(message => message.type === "decision"));
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    const read = async requestID => {
        popup.receive({type:"popupRequest",requestID,action:"read"});
        await waitFor(() => popup.sent.some(message => message.requestID === requestID));
        const response = popup.sent.find(message => message.requestID === requestID);
        assert.equal(response.status,"ready");
        return response.state;
    };
    const firstState = await read("00000000-0000-4000-8000-000000000104");
    const commandA = {version:1,operationID:"00000000-0000-4000-8000-000000000105",
        baseRevision:firstState.revision,target:{scope:{kind:"host",host:firstState.binding.host},expected:firstState.expectedHost},
        action:"edit",edits:{brightness:91}};
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000106",action:"save",
        binding:firstState.binding,destination:"host",edits:commandA.edits,command:commandA});
    await waitFor(() => writes.has(commandA.operationID));

    browser.permissions.onRemoved.emit();
    browser.permissions.onAdded.emit();
    const secondState = await read("00000000-0000-4000-8000-000000000107");
    assert.notEqual(secondState.binding.permissionGeneration,firstState.binding.permissionGeneration);
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000108",action:"preview",
        binding:secondState.binding,edits:{brightness:84}});
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true &&
        message.resolved.appearance.brightness === 84));
    const commandB = {version:1,operationID:"00000000-0000-4000-8000-000000000109",
        baseRevision:secondState.revision,target:{scope:{kind:"host",host:secondState.binding.host},expected:secondState.expectedHost},
        action:"edit",edits:{brightness:92}};
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000110",action:"save",
        binding:secondState.binding,destination:"host",edits:commandB.edits,command:commandB});
    await waitFor(() => writes.has(commandB.operationID));

    const beforeA = page.sent.filter(message => message.type === "decision").length;
    writes.get(commandA.operationID)();
    await waitFor(() => popup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000106" &&
        message.status === "saved"));
    await waitFor(() => page.sent.filter(message => message.type === "decision").length > beforeA);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).preview,true);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).resolved.appearance.brightness,84);

    writes.get(commandB.operationID)();
    await waitFor(() => popup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000110" &&
        message.status === "saved"));
    await waitFor(() => page.sent.filter(message => message.type === "decision").at(-1)?.preview === false);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).resolved.appearance.brightness,92);
    popup.disconnect();
});

test("retry after an unverified write keeps the original preview association", async () => {
    const tab = {id:93,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let projection = actualPreferenceProjection(7,{useMyTheme:true});
    let writes = 0;
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",projection:clone(projection),
    }));
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        async command => {
            writes++;
            if (writes === 1) throw new Error("native receipt unavailable");
            projection = actualPreferenceProjection(command.baseRevision + 1,{useMyTheme:true,...command.edits});
            return {version:command.version,operationID:command.operationID,revision:command.baseRevision + 1,
                scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",
                fields:{useMyTheme:true,...command.edits}};
        });
    const page = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    page.name = channel;
    connect.emit(page);
    await waitFor(() => page.sent.some(message => message.type === "decision"));
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    const readID = "00000000-0000-4000-8000-000000000098";
    popup.receive({type:"popupRequest",requestID:readID,action:"read"});
    await waitFor(() => popup.sent.some(message => message.requestID === readID && message.status === "ready"));
    const binding = popup.sent.find(message => message.requestID === readID).state.binding;
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000099",action:"preview",binding,edits:{brightness:91}});
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true &&
        message.resolved.appearance.brightness === 91));
    const operationID = "00000000-0000-4000-8000-000000000100";
    const command = {version:1,operationID,baseRevision:binding.revision,
        target:{scope:{kind:"host",host:binding.host},expected:popup.sent.find(message => message.requestID === readID).state.expectedHost},
        action:"edit",edits:{brightness:91}};
    const request = requestID => ({type:"popupRequest",requestID,action:"save",binding,destination:"host",edits:{brightness:91},command});
    popup.receive(request("00000000-0000-4000-8000-000000000101"));
    await waitFor(() => writes === 1 && popup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000101" && message.status === "unavailable"));
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000102",action:"preview",binding,edits:{brightness:84}});
    await waitFor(() => page.sent.some(message => message.type === "decision" && message.preview === true &&
        message.resolved.appearance.brightness === 84));
    popup.receive(request("00000000-0000-4000-8000-000000000103"));
    await waitFor(() => popup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000103" &&
        message.status === "saved" && message.state?.previewActive === true));
    assert.equal(writes,2);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).preview,true);
    assert.equal(page.sent.filter(message => message.type === "decision").at(-1).resolved.appearance.brightness,84);
    popup.disconnect();
});

test("B activation retires A preview while its tab lookup is unresolved", async () => {
    const tabA = {id:81,incognito:false,url:"https://a.example.test/",windowId:4,active:true};
    const tabB = {id:82,incognito:false,url:"https://b.example.test/",windowId:4,active:false};
    let selectedTab = tabA;
    let markBLookupStarted;
    let releaseBLookup;
    const bLookupStarted = new Promise(resolve => { markBLookupStarted = resolve; });
    let holdBLookup = false;
    const {browser,connect} = popupBrowser(tabA,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:preferenceProjection("a.example.test"),
    }));
    browser.tabs.query = async () => [{...selectedTab,active:true}];
    browser.tabs.get = async id => {
        if (id === tabB.id && holdBLookup) return new Promise(resolve => {
            holdBLookup = false;
            markBLookupStarted();
            releaseBLookup = () => resolve({...tabB,active:true});
        });
        const current = id === tabA.id ? tabA : tabB;
        return {...current,active:id === selectedTab.id};
    };
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}));
    const pageA = new PopupPort({id:"extension.test",tab:tabA,frameId:0,documentId:firstDocumentID,url:tabA.url});
    pageA.name = channel;
    connect.emit(pageA);
    await waitFor(() => pageA.sent.some(message => message.type === "decision"));
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await waitFor(() => popup.sent.length > 0);
    popup.receive({type:"popupRequest",requestID:secondID,action:"preview",binding:popup.sent[0].state.binding,edits:{brightness:91}});
    await waitFor(() => pageA.sent.some(message => message.type === "decision" && message.preview === true));

    selectedTab = tabB;
    holdBLookup = true;
    const staleReadID = "00000000-0000-4000-8000-000000000004";
    popup.receive({type:"popupRequest",requestID:staleReadID,action:"read"});
    await bLookupStarted;
    browser.tabs.onActivated.emit({tabId:tabB.id,windowId:tabB.windowId});
    const clearedBefore = pageA.sent.filter(message => message.type === "decision" && message.preview === false).length;
    browser.tabs.onUpdated.emit(tabB.id,{status:"complete"});
    browser.tabs.onUpdated.emit(tabB.id,{title:"B is still selected"});
    browser.tabs.onUpdated.emit(tabB.id,{status:"loading"});
    await waitFor(() => pageA.sent.filter(message => message.type === "decision" && message.preview === false).length > clearedBefore);
    const clearedCount = pageA.sent.filter(message => message.type === "decision" && message.preview === false).length;
    releaseBLookup();
    await waitFor(() => popup.sent.some(message => message.requestID === staleReadID));
    assert.equal(popup.sent.find(message => message.requestID === staleReadID).status,"unavailable");
    assert.equal(popup.sent.find(message => message.requestID === staleReadID).state,undefined);
    assert.equal(pageA.sent.filter(message => message.type === "decision" && message.preview === false).length,clearedCount);
    popup.disconnect();
});

test("activation in another window does not invalidate the still-focused A preview", async () => {
    const tabA = {id:86,incognito:false,url:"https://a.example.test/",windowId:4,active:true};
    const tabB = {id:87,incognito:false,url:"https://b.example.test/",windowId:5,active:true};
    let holdARead = false;
    let markAReadStarted;
    let releaseARead;
    const aReadStarted = new Promise(resolve => { markAReadStarted = resolve; });
    const {browser,connect} = popupBrowser(tabA,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:preferenceProjection("a.example.test"),
    }));
    browser.tabs.query = async () => [{...tabA,active:true}];
    browser.tabs.get = async id => {
        if (id === tabA.id && holdARead) return new Promise(resolve => {
            holdARead = false;
            markAReadStarted();
            releaseARead = () => resolve({...tabA,active:true});
        });
        return id === tabA.id ? {...tabA,active:true} : {...tabB,active:false};
    };
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}));
    const pageA = new PopupPort({id:"extension.test",tab:tabA,frameId:0,documentId:firstDocumentID,url:tabA.url});
    pageA.name = channel;
    connect.emit(pageA);
    await waitFor(() => pageA.sent.some(message => message.type === "decision"));
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
    await waitFor(() => popup.sent.length > 0);
    popup.receive({type:"popupRequest",requestID:secondID,action:"preview",binding:popup.sent[0].state.binding,edits:{brightness:91}});
    await waitFor(() => pageA.sent.some(message => message.type === "decision" && message.preview === true));
    const clearedBefore = pageA.sent.filter(message => message.type === "decision" && message.preview === false).length;
    holdARead = true;
    popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000003",action:"read"});
    await aReadStarted;
    browser.tabs.onActivated.emit({tabId:tabB.id,windowId:tabB.windowId});
    releaseARead();
    await waitFor(() => popup.sent.some(message =>
        message.requestID === "00000000-0000-4000-8000-000000000003" && message.status === "ready"));
    assert.equal(pageA.sent.filter(message => message.type === "decision" && message.preview === false).length,clearedBefore);
    popup.disconnect();
});

test("packaged popup reads device pause state on an internal Safari page", async () => {
    const tab = {id:31,incognito:false,url:"safari-web-extension://extension.test/Generated/popup.html",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async () => { throw new Error("site snapshot is not available"); });
    routeDocuments(browser,evaluate,async () => ({status:"unknown"}),undefined,undefined,async () => true);
    let id = 0;
    const dom = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    await waitFor(() => dom.popupPorts.length === 1);
    assert.equal(dom.popupPorts[0].closed,false);
    await waitFor(() => dom.popupPorts[0].sent.length > 0);
    await waitFor(() => dom.popupPorts[0]?.peer?.sent.length > 0);
    await waitFor(() => dom.window.document.querySelector(".pause")?.textContent.includes("On"));
    const pause = dom.window.document.querySelector(".pause");
    assert.match(pause.textContent,/Pause Everywhere: On/);
    assert.equal(pause.disabled,true);
    assert.equal(dom.window.document.querySelector(".host").textContent,"No confirmed website");
    dom.window.close();
});

test("temporary writes refresh a same-host page that replaced its document while storage was pending", async () => {
    const tab = {id:89,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const storage = memoryStorage();
    const baseSet = storage.set.bind(storage);
    let writeCount = 0;
    let holdNextWrite = false;
    let releaseHeldWrite;
    let markWriteStarted;
    const writeStarted = new Promise(resolve => { markWriteStarted = resolve; });
    storage.set = async value => {
        writeCount++;
        if (holdNextWrite) {
            holdNextWrite = false;
            markWriteStarted();
            await new Promise(resolve => { releaseHeldWrite = resolve; });
        }
        return baseSet(value);
    };
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:preferenceProjection(),
    }));
    const temporary = createTemporaryActivationStore(storage,browser.tabs,() => sessionID);
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),temporary);
    const firstPage = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    firstPage.name = channel;
    connect.emit(firstPage);
    const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(popup);
    const reply = requestID => popup.sent.find(message => message.requestID === requestID);
    try {
        await waitFor(() => firstPage.sent.some(message => message.type === "decision"));
        popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
        await waitFor(() => reply(sessionID)?.status === "ready");
        const binding = reply(sessionID).state.binding;
        writeCount = 0;
        popup.receive({type:"popupRequest",requestID:secondID,action:"temporary",binding,active:true});
        await waitFor(() => reply(secondID)?.status === "ready");
        await waitFor(() => firstPage.sent.some(message => message.type === "decision" && message.temporaryActivation === true));
        assert.equal(writeCount,1);

        const turnOffID = "00000000-0000-4000-8000-000000000003";
        holdNextWrite = true;
        popup.receive({type:"popupRequest",requestID:turnOffID,action:"temporary",binding,active:false});
        await writeStarted;
        assert.equal(writeCount,2);

        browser.tabs.onUpdated.emit(tab.id,{status:"loading"});
        assert.equal(firstPage.closed,true);
        const replacementPage = new PopupPort({id:"extension.test",tab,frameId:0,documentId:secondDocumentID,url:tab.url});
        replacementPage.name = channel;
        connect.emit(replacementPage);
        await waitFor(() => replacementPage.sent.some(message =>
            message.type === "decision" && message.temporaryActivation === true));
        const invalidationsBeforeWrite = replacementPage.sent.filter(message => message.type === "invalidate").length;

        releaseHeldWrite();
        await waitFor(() => !!reply(turnOffID));
        assert.equal(reply(turnOffID).status,"unavailable");
        await waitFor(() => replacementPage.sent.some(message =>
            message.type === "decision" && message.temporaryActivation === false));
        assert.ok(replacementPage.sent.filter(message => message.type === "invalidate").length > invalidationsBeforeWrite);
        assert.equal(temporary.read(tab.id,false,"example.test"),false);
        assert.equal(writeCount,2);
    } finally {
        releaseHeldWrite?.();
        popup.disconnect();
        firstPage.disconnect();
    }
});

for (const replacement of [
    {name:"same host",host:"example.test",incognito:false,refresh:true},
    {name:"different host",host:"replacement.test",incognito:false,refresh:false},
    {name:"different private context",host:"example.test",incognito:true,refresh:false},
]) {
    test(`saved writes ${replacement.refresh ? "refresh" : "do not refresh"} a replacement at a ${replacement.name}`, async () => {
        const initialTab = {id:91,incognito:false,url:"https://example.test/",windowId:4,active:true};
        let activeTab = initialTab;
        let projection = actualPreferenceProjection(7,{useMyTheme:true,brightness:100});
        const {browser,connect} = popupBrowser(initialTab,async (_application,message) => ({
            version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",projection:clone(projection),
        }));
        browser.tabs.query = async () => [{...activeTab,active:true}];
        browser.tabs.get = async id => id === activeTab.id ? {...activeTab,active:true} : undefined;
        let writes = 0;
        let releaseWrite;
        let markWriteStarted;
        const writeStarted = new Promise(resolve => { markWriteStarted = resolve; });
        routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
            command => new Promise(resolve => {
                writes++;
                markWriteStarted();
                releaseWrite = () => {
                    const fields = replacement.host === "example.test"
                        ? {useMyTheme:true,...command.edits} : {useMyTheme:true,brightness:100};
                    projection = actualPreferenceProjection(command.baseRevision + 1,fields,replacement.host);
                    resolve({version:command.version,operationID:command.operationID,revision:command.baseRevision + 1,
                        scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",
                        fields:{useMyTheme:true,...command.edits}});
                };
            }));
        const firstPage = new PopupPort({id:"extension.test",tab:initialTab,frameId:0,documentId:firstDocumentID,url:initialTab.url});
        firstPage.name = channel;
        connect.emit(firstPage);
        const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
        connect.emit(popup);
        let replacementPage;
        try {
            await waitFor(() => firstPage.sent.some(message => message.type === "decision"));
            popup.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000031",action:"read"});
            await waitFor(() => popup.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000031" &&
                message.status === "ready"));
            const binding = popup.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000031").state.binding;
            const command = {version:1,operationID:"00000000-0000-4000-8000-000000000032",baseRevision:binding.revision,
                target:{scope:{kind:"host",host:binding.host},expected:binding.expectedHost},
                action:"edit",edits:{brightness:91}};
            const saveID = "00000000-0000-4000-8000-000000000033";
            popup.receive({type:"popupRequest",requestID:saveID,action:"save",binding,destination:"host",
                edits:command.edits,command});
            await writeStarted;

            activeTab = {id:initialTab.id,incognito:replacement.incognito,url:`https://${replacement.host}/`,windowId:4,active:true};
            projection = actualPreferenceProjection(7,{useMyTheme:true,brightness:100},replacement.host);
            browser.tabs.onUpdated.emit(initialTab.id,{status:"loading"});
            assert.equal(firstPage.closed,true);
            replacementPage = new PopupPort({id:"extension.test",tab:activeTab,frameId:0,
                documentId:secondDocumentID,url:activeTab.url});
            replacementPage.name = channel;
            connect.emit(replacementPage);
            await waitFor(() => replacementPage.sent.length > 0 || replacementPage.closed);
            assert.equal(replacementPage.closed,false,JSON.stringify(replacementPage.sent));
            await waitFor(() => replacementPage.sent.some(message => message.type === "decision"));
            const beforeDecisions = replacementPage.sent.filter(message => message.type === "decision").length;
            const beforeInvalidations = replacementPage.sent.filter(message => message.type === "invalidate").length;

            releaseWrite();
            await waitFor(() => popup.sent.some(message => message.requestID === saveID && message.status === "saved"));
            assert.equal(writes,1);
            const savedReply = popup.sent.find(message => message.requestID === saveID && message.status === "saved");
            assert.equal(savedReply.state?.binding.document,secondDocumentID);
            assert.equal(savedReply.state?.binding.host,replacement.host);
            assert.equal(savedReply.state?.binding.privateBrowsing,replacement.incognito);
            if (replacement.refresh) {
                await waitFor(() => replacementPage.sent.some(message => message.type === "decision" &&
                    message.resolved.appearance.brightness === 91));
                assert.ok(replacementPage.sent.filter(message => message.type === "decision").length > beforeDecisions);
                assert.ok(replacementPage.sent.filter(message => message.type === "invalidate").length > beforeInvalidations);
            } else {
                assert.equal(replacementPage.sent.filter(message => message.type === "decision").length,beforeDecisions);
                assert.equal(replacementPage.sent.filter(message => message.type === "invalidate").length,beforeInvalidations);
            }
        } finally {
            releaseWrite?.();
            if (!popup.closed) popup.disconnect();
            if (!firstPage.closed) firstPage.disconnect();
            if (replacementPage && !replacementPage.closed) replacementPage.disconnect();
        }
    });
}

for (const replacement of [
    {name:"different host",url:"https://other.test/",incognito:false},
    {name:"different private context",url:"https://example.test/",incognito:true},
]) {
    test(`temporary write does not refresh a replacement at a ${replacement.name}`, async () => {
        const initialTab = {id:90,incognito:false,url:"https://example.test/",windowId:4,active:true};
        let activeTab = initialTab;
        const storage = memoryStorage();
        const baseSet = storage.set.bind(storage);
        let releaseHeldWrite;
        let markWriteStarted;
        const writeStarted = new Promise(resolve => { markWriteStarted = resolve; });
        let holdNextWrite = false;
        storage.set = async value => {
            if (holdNextWrite) {
                holdNextWrite = false;
                markWriteStarted();
                await new Promise(resolve => { releaseHeldWrite = resolve; });
            }
            return baseSet(value);
        };
        const {browser,connect} = popupBrowser(initialTab,async (_application,message) => ({
            version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
            projection:preferenceProjection(new URL(activeTab.url).hostname),
        }));
        browser.tabs.query = async () => [{...activeTab,active:true}];
        browser.tabs.get = async id => id === activeTab.id ? {...activeTab,active:true} : undefined;
        const temporary = createTemporaryActivationStore(storage,browser.tabs,() => sessionID);
        routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),temporary);
        const firstPage = new PopupPort({id:"extension.test",tab:initialTab,frameId:0,documentId:firstDocumentID,url:initialTab.url});
        firstPage.name = channel;
        connect.emit(firstPage);
        const popup = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
        connect.emit(popup);
        const reply = requestID => popup.sent.find(message => message.requestID === requestID);
        try {
            await waitFor(() => firstPage.sent.some(message => message.type === "decision"));
            popup.receive({type:"popupRequest",requestID:sessionID,action:"read"});
            await waitFor(() => reply(sessionID)?.status === "ready");
            holdNextWrite = true;
            popup.receive({type:"popupRequest",requestID:secondID,action:"temporary",binding:reply(sessionID).state.binding,active:true});
            await writeStarted;

            browser.tabs.onUpdated.emit(initialTab.id,{status:"loading"});
            activeTab = {...initialTab,url:replacement.url,incognito:replacement.incognito};
            const replacementPage = new PopupPort({id:"extension.test",tab:activeTab,frameId:0,
                documentId:secondDocumentID,url:activeTab.url});
            replacementPage.name = channel;
            connect.emit(replacementPage);
            await waitFor(() => replacementPage.sent.some(message => message.type === "decision"));
            assert.equal(replacementPage.sent.some(message =>
                message.type === "decision" && message.temporaryActivation === true),false);
            const invalidationsBeforeWrite = replacementPage.sent.filter(message => message.type === "invalidate").length;

            releaseHeldWrite();
            await waitFor(() => !!reply(secondID));
            assert.equal(replacementPage.sent.filter(message => message.type === "invalidate").length,invalidationsBeforeWrite);
            assert.equal(replacementPage.sent.some(message =>
                message.type === "decision" && message.temporaryActivation === true),false);
        } finally {
            releaseHeldWrite?.();
            popup.disconnect();
            firstPage.disconnect();
        }
    });
}

test("temporary action readback completes before an unavailable page refresh", async () => {
    const tab = {id:89,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:actualPreferenceProjection(7,{useMyTheme:true}),
    }));
    const temporary = createTemporaryActivationStore(memoryStorage(),browser.tabs,() => sessionID);
    let accessStatus = "unknown";
    routeDocuments(browser,realEvaluate,async () => ({status:accessStatus}),temporary);
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    const dom = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    await waitFor(() => dom.window.document.querySelector(".host")?.textContent === "example.test");
    const button = label => [...dom.window.document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    await waitFor(() => button("Temporary On")?.disabled === false);
    button("Temporary On").click();
    await waitFor(() => dom.window.document.querySelector(".message").textContent.includes("Temporary choice stored"));
    assert.equal(dom.window.document.querySelector(".host").textContent,"example.test");
    assert.equal(button("Temporary Off").disabled,false);
    assert.equal(temporary.read(tab.id,false,"example.test"),true);
    accessStatus = "inactive";
    button("Temporary Off").click();
    await waitFor(() => dom.popupPorts[0].sent.filter(message => message.action === "temporary").length === 2);
    const offRequest = dom.popupPorts[0].sent.filter(message => message.action === "temporary")[1];
    await waitFor(() => dom.popupPorts[0].peer.sent.some(message => message.requestID === offRequest.requestID && message.status === "ready"));
    assert.equal(dom.window.document.querySelector(".host").textContent,"example.test");
    assert.equal(temporary.read(tab.id,false,"example.test"),false);
    dom.window.close();
});

test("packaged popup treats an absent pause value as off after a successful read", async () => {
    const tab = {id:44,incognito:false,url:"safari-web-extension://extension.test/Generated/popup.html",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async () => { throw new Error("site snapshot is not available"); });
    const nativeRuntime = {id:"extension.test",async sendNativeMessage(_application,message) {
        return {version:1,requestID:message.requestID,status:"success",snapshot:{
            version:1,revision:0,scope:{kind:"device"},incarnation:"device",fields:{},
        }};
    }};
    const pauseValue = () => readPauseEverywhereValue(createPauseEverywhereReader(nativeRuntime,() => sessionID));
    routeDocuments(browser,evaluate,async () => ({status:"unknown"}),undefined,undefined,pauseValue);
    let id = 0;
    const dom = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    await waitFor(() => dom.window.document.querySelector(".pause")?.textContent.includes("Off"));
    assert.match(dom.window.document.querySelector(".pause").textContent,/Pause Everywhere: Off/);
    assert.equal(dom.window.document.querySelector(".pause").disabled,true);
    dom.window.close();
});

test("packaged popup keeps pause unknown when its native read fails", async () => {
    const tab = {id:45,incognito:false,url:"safari-web-extension://extension.test/Generated/popup.html",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async () => { throw new Error("site snapshot is not available"); });
    const nativeRuntime = {id:"extension.test",async sendNativeMessage() {
        return {version:1,requestID:sessionID,status:"failure",error:"unavailable"};
    }};
    const pauseValue = () => readPauseEverywhereValue(createPauseEverywhereReader(nativeRuntime,() => sessionID));
    routeDocuments(browser,evaluate,async () => ({status:"unknown"}),undefined,undefined,pauseValue);
    let id = 0;
    const dom = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    await waitFor(() => dom.popupPorts[0]?.peer?.sent.some(message => message.status === "ready"));
    await new Promise(resolve => setImmediate(resolve));
    assert.match(dom.window.document.querySelector(".pause").textContent,/Pause Everywhere: Unknown/);
    dom.window.close();
});

test("mounted popup retries an initial failed website read and restores preview", async () => {
    const tab = {id:46,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let failPopupRead = false;
    let failedPopupReads = 0;
    const {browser,connect} = popupBrowser(tab,async (_application,message) => {
        if (failPopupRead) {
            failPopupRead = false;
            failedPopupReads++;
            return {version:1,requestID:message.requestID,status:"failure",error:"temporary native read failure"};
        }
        return {
            version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
            projection:actualPreferenceProjection(7,{useMyTheme:true}),
        };
    });
    const temporary = createTemporaryActivationStore(memoryStorage(),browser.tabs,() => sessionID);
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),temporary);
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    const dom = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`,() => {
        failPopupRead = true;
    });
    const document = dom.window.document;
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    const popupResponses = () => dom.popupPorts[0]?.peer?.sent.filter(message => message.type === "popupResponse") ?? [];
    try {
        await waitFor(() => popupResponses().some(message =>
            message.state?.binding.host === "example.test" && message.state.revision === null));
        await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
        const failedRead = popupResponses().find(message =>
            message.state?.binding.host === "example.test" && message.state.revision === null);
        assert.equal(failedRead.status,"ready");
        assert.equal(failedPopupReads,1);
        assert.equal(button("Retry reading current website")?.disabled,false);
        assert.equal(button("Temporary On")?.disabled,false);
        assert.equal(button("Preview")?.disabled,true);
        const brightness = document.querySelector("#brightness");
        brightness.value = "91";
        brightness.dispatchEvent(new dom.window.Event("input",{bubbles:true}));
        await waitFor(() => button("Discard")?.disabled === false);

        button("Retry reading current website").click();
        await waitFor(() => popupResponses().some(message =>
            message.state?.binding.host === "example.test" && message.state.revision === 7));
        await waitFor(() => button("Preview")?.disabled === false);
        assert.equal(document.querySelector(".host").textContent,"example.test");
        assert.equal(brightness.value,"91");
        assert.equal(button("Retry reading current website"),undefined);
        assert.equal(button("Temporary On")?.disabled,false);
        assert.deepEqual(dom.popupPorts[0].sent.map(message => message.action),["read","read"]);
    } finally {
        dom.window.close();
    }
});

test("mounted popup does not offer website retry for a confirmed non-website binding", async () => {
    const tab = {id:47,incognito:false,url:"safari-web-extension://extension.test/Generated/popup.html",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async () => { throw new Error("site snapshot is unavailable"); });
    routeDocuments(browser,realEvaluate,async () => ({status:"unknown"}));
    let id = 0;
    const dom = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = dom.window.document;
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    try {
        await waitFor(() => dom.popupPorts[0]?.peer?.sent.some(message =>
            message.type === "popupResponse" && message.state?.binding.host === null && message.state.revision === null));
        await waitFor(() => document.querySelector(".host")?.textContent === "No confirmed website");
        assert.equal(button("Retry reading current website"),undefined);
        assert.equal(button("Preview")?.disabled,true);
        assert.deepEqual(dom.popupPorts[0].sent.map(message => message.action),["read"]);
    } finally {
        dom.window.close();
    }
});

test("popup hides stale editor and blocks new edits after an unavailable state read", async () => {
    const tab = {id:46,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:actualPreferenceProjection(7,{useMyTheme:true}),
    }));
    const originalQuery = browser.tabs.query.bind(browser.tabs);
    let failNextQuery = false;
    browser.tabs.query = async query => {
        if (failNextQuery) { failNextQuery = false; throw new Error("transient active tab failure"); }
        return originalQuery(query);
    };
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}));
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    const dom = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = dom.window.document;
    await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
    const brightness = document.querySelector("#brightness");
    brightness.value = "91";
    brightness.dispatchEvent(new dom.window.Event("input",{bubbles:true}));
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    await waitFor(() => button("Discard")?.disabled === false);
    failNextQuery = true;
    button("Discard").click();
    await waitFor(() => document.querySelector(".host")?.textContent === "No confirmed website");
    assert.equal(brightness.value,"91");
    assert.equal(brightness.disabled,true);
    assert.equal(document.querySelector("#activation").disabled,true);
    assert.equal(button("Temporary On").disabled,true);
    assert.equal(button("Save to this host").disabled,true);
    await waitFor(() => !!button("Retry reading current website") && !button("Retry reading current website").disabled);
    const sentBeforeRetry = dom.popupPorts[0].sent.length;
    button("Retry reading current website").click();
    await waitFor(() => document.querySelector(".host").textContent === "example.test" && !brightness.disabled);
    assert.equal(brightness.value,"91");
    assert.equal(button("Retry reading current website"),undefined);
    assert.equal(dom.popupPorts[0].sent.length,sentBeforeRetry + 1);
    assert.equal(dom.popupPorts[0].sent.filter(message => message.action === "save").length,0);
    dom.window.close();
});

test("unavailable discard with another active preview keeps the mounted draft retryable", async () => {
    const tab = {id:53,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:actualPreferenceProjection(7,{useMyTheme:true}),
    }));
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}));
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    const owner = new PopupPort({id:"extension.test",url:browser.runtime.getURL("Generated/popup.html")});
    connect.emit(owner);
    owner.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000140",action:"read"});
    await waitFor(() => owner.sent.some(message => message.requestID === "00000000-0000-4000-8000-000000000140"));
    const ownerState = owner.sent.find(message => message.requestID === "00000000-0000-4000-8000-000000000140").state;
    owner.receive({type:"popupRequest",requestID:"00000000-0000-4000-8000-000000000141",action:"preview",
        binding:ownerState.binding,edits:{brightness:84}});
    await waitFor(() => receiver.sent.some(message => message.type === "decision" && message.preview === true));
    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    try {
        await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
        const brightness = document.querySelector("#brightness");
        brightness.value = "91";
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
        await waitFor(() => !button("Preview").disabled);
        const popupPort = popup.popupPorts[0];
        const background = popupPort.peer;
        const originalPost = background.postMessage.bind(background);
        let discardRequestID;
        const originalPopupPost = popupPort.postMessage.bind(popupPort);
        popupPort.postMessage = message => {
            if (message.action === "discard") discardRequestID = message.requestID;
            originalPopupPost(message);
        };
        background.postMessage = message => {
            if (message.requestID === discardRequestID && message.status === "ready")
                return originalPost({...message,status:"unavailable",state:{...message.state,previewActive:true}});
            originalPost(message);
        };
        const messageBeforeDiscard = document.querySelector(".message").textContent;
        button("Discard").click();
        await waitFor(() => document.querySelector(".message")?.textContent !== messageBeforeDiscard);
        assert.equal(document.querySelector(".message").textContent,
            "The current tab or permission state could not be confirmed.");
        assert.equal(brightness.value,"91");
        assert.equal(button("Discard").disabled,false);
        assert.equal(receiver.sent.filter(message => message.type === "decision").at(-1).preview,true);
        assert.equal(receiver.sent.filter(message => message.type === "decision").at(-1).resolved.appearance.brightness,84);
    } finally {
        popup.window.close();
        owner.disconnect();
    }
});

test("popup can retry an unavailable initial read without enabling edits", async () => {
    const tab = {id:47,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:actualPreferenceProjection(7,{useMyTheme:true}),
    }));
    const originalQuery = browser.tabs.query.bind(browser.tabs);
    let failInitialRead = false;
    let failedQueries = 0;
    browser.tabs.query = async query => {
        if (failInitialRead && query?.active && query?.currentWindow) {
            failInitialRead = false;
            failedQueries++;
            throw new Error("initial active tab read failed");
        }
        return originalQuery(query);
    };
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}));
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    await waitFor(() => receiver.sent.some(message => message.type === "decision"));
    let id = 0;
    const dom = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`,() => {
        failInitialRead = true;
    });
    const document = dom.window.document;
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    try {
        await waitFor(() => dom.popupPorts[0]?.peer?.sent.some(message => message.type === "popupResponse" &&
            message.status === "unavailable" && message.state === undefined));
        assert.equal(failedQueries,1);
        const firstRequest = dom.popupPorts[0].sent.find(message => message.action === "read");
        assert.ok(firstRequest);
        assert.equal(dom.popupPorts[0].sent.filter(message => message.action === "save").length,0);
        await waitFor(() => !!button("Retry reading current website") && !button("Retry reading current website").disabled);
        assert.equal(document.querySelector(".host").textContent,"No confirmed website");
        assert.equal(button("Temporary On").disabled,true);
        assert.equal(button("Restore").disabled,true);
        assert.equal(button("Preview").disabled,true);
        assert.equal(button("Save to this host").disabled,true);
        button("Retry reading current website").click();
        await waitFor(() => dom.popupPorts[0].peer.sent.some(message => message.type === "popupResponse" &&
            message.requestID !== firstRequest.requestID && message.status === "ready"));
        const retryRequest = dom.popupPorts[0].sent.filter(message => message.action === "read")
            .find(message => message.requestID !== firstRequest.requestID);
        assert.ok(retryRequest);
        const retryResponse = dom.popupPorts[0].peer.sent.find(message => message.requestID === retryRequest.requestID);
        assert.equal(retryResponse.status,"ready",JSON.stringify(retryResponse));
        await waitFor(() => document.querySelector(".host").textContent === "example.test");
        assert.equal(button("Retry reading current website"),undefined);
        assert.equal(document.querySelector("#brightness").disabled,false);
        assert.equal(dom.popupPorts[0].sent.filter(message => message.action === "save").length,0);
    } finally {
        dom.window.close();
    }
});

test("popup reconnects only after explicit retry when its initial connection throws", async () => {
    const tab = {id:50,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:actualPreferenceProjection(7,{useMyTheme:true}),
    }));
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}));
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    let attempts = 0;
    const dom = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`,() => {
        attempts++;
        if (attempts === 1) throw new Error("temporary popup connection failure");
    });
    const button = label => [...dom.window.document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    try {
        await waitFor(() => dom.window.document.querySelector(".message")?.textContent.includes("connection is unavailable"));
        await waitFor(() => !!button("Retry reading current website") && !button("Retry reading current website").disabled);
        assert.equal(attempts,1);
        assert.equal(dom.window.document.querySelector(".host").textContent,"No confirmed website");
        button("Retry reading current website").click();
        await waitFor(() => dom.window.document.querySelector(".host").textContent === "example.test");
        assert.equal(attempts,2);
        assert.equal(dom.popupPorts.length,1);
    } finally {
        dom.window.close();
    }
});

test("failed reconnect marks the retained editor unconfirmed until explicit read retry", async () => {
    const tab = {id:54,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:actualPreferenceProjection(7,{useMyTheme:true}),
    }));
    let writeCommand;
    let failWrite;
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        command => { writeCommand = clone(command); return new Promise((_resolve,reject) => {
            failWrite = () => reject(new Error("temporary writer failure"));
        }); });
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    let attempts = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`,() => {
        attempts++;
        if (attempts === 2) throw new Error("reconnect unavailable");
    });
    const document = popup.window.document;
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    try {
        await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
        const brightness = document.querySelector("#brightness");
        brightness.value = "91";
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
        await waitFor(() => button("Save to this host")?.disabled === false);
        button("Save to this host").click();
        await waitFor(() => !!writeCommand && !!failWrite);
        failWrite();
        await waitFor(() => document.querySelector(".message")?.textContent.includes("receipt is unresolved"));
        assert.equal(document.querySelector(".host").textContent,"example.test");
        popup.popupPorts[0].disconnect();
        button("Retry save to this host").click();
        await waitFor(() => document.querySelector(".message")?.textContent.includes("connection is unavailable"));
        assert.equal(document.querySelector(".host").textContent,"No confirmed website");
        assert.equal(brightness.value,"91");
        assert.equal(brightness.disabled,true);
        assert.equal(attempts,2);
        assert.equal(popup.popupPorts.length,1);
        button("Retry reading current website").click();
        await waitFor(() => popup.popupPorts.length === 2 && document.querySelector(".host").textContent === "example.test");
        assert.equal(brightness.value,"91");
        assert.equal(button("Retry save to this host").disabled,false);
    } finally {
        failWrite?.();
        popup.window.close();
    }
});

test("mounted popup rechecks the editor after a saved write cannot be reread", async () => {
    const tab = {id:55,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let revision = 8;
    let fields = {useMyTheme:true};
    let failNextRead = false;
    const {browser,connect} = popupBrowser(tab,async (_application,message) => {
        if (failNextRead) {
            failNextRead = false;
            throw new Error("post-write projection unavailable");
        }
        return {version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
            projection:actualPreferenceProjection(revision,fields)};
    });
    const writeAttempts = [];
    let committedWrites = 0;
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        async command => {
            writeAttempts.push(clone(command));
            if (writeAttempts.length === 1) {
                revision = command.baseRevision + 1;
                fields = {useMyTheme:true,...command.edits};
                committedWrites++;
                failNextRead = true;
                throw new Error("write committed but its response was lost");
            }
            return {version:command.version,operationID:command.operationID,revision,
                scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",fields:{...fields}};
        });
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    let port;
    const responses = () => port.peer.sent.filter(message => message.type === "popupResponse");
    try {
        await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
        port = popup.popupPorts[0];
        const initial = responses().find(message => message.status === "ready");
        assert.equal(initial.state.revision,8);
        const initialMessage = document.querySelector(".message").textContent;
        const brightness = document.querySelector("#brightness");
        brightness.value = "91";
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
        await waitFor(() => button("Save to this host")?.disabled === false);
        button("Save to this host").click();
        await waitFor(() => responses().some(message => message.action === undefined && message.status === "unavailable" &&
            message.state?.binding.revision === null));
        const unresolved = responses().find(message => message.status === "unavailable" && message.state?.binding.revision === null);
        assert.ok(unresolved);
        assert.equal(samePopupEditor(initial.state.binding,unresolved.state.binding),true);
        const firstSave = port.sent.find(message => message.type === "popupRequest" && message.action === "save");
        assert.ok(firstSave);
        assert.equal(firstSave.command.baseRevision,8);
        assert.equal(committedWrites,1);

        await waitFor(() => document.querySelector(".message").textContent !== initialMessage);
        assert.equal(document.querySelector(".host").textContent,"No confirmed website");
        assert.equal(document.querySelector("#brightness").value,"91");
        assert.equal(document.querySelector("#brightness").disabled,true);
        assert.equal(button("Retry reading current website")?.disabled,false);
        assert.equal(button("Retry save to this host")?.disabled,false);
        assert.match(document.querySelector(".message").textContent,/could not be confirmed/);

        button("Retry reading current website").click();
        await waitFor(() => responses().some(message => message.status === "ready" && message.state?.revision === 9));
        await waitFor(() => document.querySelector(".host").textContent === "example.test");
        assert.equal(document.querySelector(".host").textContent,"example.test");
        assert.equal(document.querySelector("#brightness").value,"91");
        assert.equal(document.querySelector("#brightness").disabled,true);
        assert.equal(button("Retry save to this host")?.disabled,false);
        assert.equal(writeAttempts.length,1);

        button("Retry save to this host").click();
        await waitFor(() => writeAttempts.length === 2 &&
            responses().some(message => message.status === "saved" && message.state?.revision === 9));
        assert.deepEqual(writeAttempts[1],writeAttempts[0]);
        assert.equal(committedWrites,1);
        assert.equal(button("Save to this host").disabled,true);
    } finally {
        popup.window.close();
    }
});

test("packaged popup preview, discard, and save reach the real document receiver", async () => {
    const tab = {id:32,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const replacementTab = {id:33,incognito:false,url:"https://replacement.test/",windowId:4,active:false};
    let selectedTab = tab;
    let currentProjection = actualPreferenceProjection(7,{useMyTheme:true});
    let failNextRead = false;
    const {browser,connect} = popupBrowser(tab,async (_application,message) => {
        if (failNextRead) { failNextRead = false; throw new Error("transient read failure"); }
        return {version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
            projection:clone(currentProjection)};
    });
    browser.tabs.query = async () => [{...selectedTab,active:true}];
    browser.tabs.get = async id => ({...(id === tab.id ? tab : replacementTab),active:id === selectedTab.id});
    const originalQuery = browser.tabs.query.bind(browser.tabs);
    let failNextQuery = false;
    browser.tabs.query = async query => {
        if (failNextQuery) { failNextQuery = false; throw new Error("transient tab read failure"); }
        return originalQuery(query);
    };
    const written = [];
    let writeCount = 0;
    let finishFirstWrite;
    const writePreference = async command => {
        written.push(clone(command));
        writeCount++;
        if (writeCount === 1) return new Promise((_resolve,reject) => { finishFirstWrite = reject; });
        const receiptRevision = command.baseRevision + 1;
        currentProjection = actualPreferenceProjection(receiptRevision + 1,{useMyTheme:true,...command.edits});
        selectedTab = replacementTab;
        return {
            version:command.version,operationID:command.operationID,revision:receiptRevision,
            scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",
            fields:{useMyTheme:true,...command.edits},
        };
    };
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),
        undefined,writePreference);

    const pageDOM = new JSDOM("<!doctype html><html><body><p>site content</p></body></html>",{
        url:tab.url,pretendToBeVisual:true,
    });
    const media = {matches:false,addEventListener(){},removeEventListener(){}};
    Object.defineProperty(pageDOM.window,"matchMedia",{value:() => media});
    Object.defineProperty(pageDOM.window.document,"hasFocus",{value:() => true});
    const effects = [];
    const renderer = {createAppearanceEffect(options) {
        const effect = {
            appearance:{...options.appearance},disposed:false,
            dispose() { this.disposed = true; },
            refresh() {},invalidateResource() {},withOutputSuspended(read) { return read(); },
        };
        effects.push(effect);
        return effect;
    }};
    let contentPort;
    const stopContent = installContent(pageDOM.window,() => {
        contentPort = connectedPort(connect,channel,{id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
        return contentPort;
    },renderer,{isOwnedNode:() => false});

    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    await waitFor(() => popup.popupPorts.length === 1);
    assert.equal(popup.popupPorts[0].closed,false);
    await waitFor(() => popup.popupPorts[0].sent.length > 0);
    await waitFor(() => popup.popupPorts[0]?.peer?.sent.length > 0);
    await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
    assert.equal(document.querySelector(".host").textContent,"example.test");

    const brightness = document.querySelector("#brightness");
    const setBrightness = value => {
        brightness.value = String(value);
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
    };
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    const click = label => button(label).click();
    setBrightness(91);
    await waitFor(() => button("Save as default").disabled === false);
    await waitFor(() => button("Preview").disabled === false);
    click("Preview");
    await waitFor(() => effects.some(effect => !effect.disposed && effect.appearance.brightness === 91));
    const previewEffect = effects.filter(effect => effect.appearance.brightness === 91).at(-1);
    assert.equal(previewEffect.disposed,false);

    failNextQuery = true;
    click("Discard");
    await waitFor(() => document.querySelector(".message").textContent.includes("could not be confirmed"));
    assert.equal(brightness.value,"91");
    click("Discard");
    await waitFor(() => effects.some(effect => !effect.disposed && effect.appearance.brightness === 100));
    assert.equal(previewEffect.disposed,true);

    setBrightness(91);
    await waitFor(() => button("Preview").disabled === false);
    click("Preview");
    await waitFor(() => effects.at(-1)?.appearance.brightness === 91 && !effects.at(-1)?.disposed);
    const savePreviewEffect = effects.at(-1);
    const hostSave = button("Save to this host");
    await waitFor(() => hostSave.disabled === false);
    hostSave.click();
    await waitFor(() => writeCount === 1 && button("Retry save to this host").disabled === false);
    button("Retry save to this host").click();
    await delay(5);
    assert.equal(writeCount,1);
    failNextRead = true;
    finishFirstWrite(new Error("response was lost after dispatch"));
    await waitFor(() => document.querySelector(".message").textContent.includes("unresolved"));
    const operationID = written[0].operationID;
    popup.popupPorts[0].disconnect();
    assert.equal(popup.popupPorts[0].closed,true);
    const retry = button("Retry save to this host");
    assert.ok(retry);
    await waitFor(() => button("Retry save to this host").disabled === false);
    retry.click();
    await waitFor(() => popup.popupPorts.length === 2 && written.length === 2);
    assert.equal(written[1].operationID,operationID);
    await waitFor(() => document.querySelector(".message").textContent.includes("completed for the previous editor"));
    assert.match(document.querySelector(".message").textContent,/draft is cleared/);
    assert.equal(document.querySelector(".host").textContent,"replacement.test");
    assert.equal(brightness.value,"100");
    setBrightness(84);
    await waitFor(() => brightness.value === "84");
    assert.equal(document.querySelector(".host").textContent,"replacement.test");
    assert.equal(writeCount,2);
    assert.equal(written[1].operationID,operationID);
    assert.deepEqual(written[1],written[0]);
    assert.equal(currentProjection.revision,9);
    await waitFor(() => effects.at(-1) !== savePreviewEffect && effects.at(-1)?.appearance.brightness === 91 && !effects.at(-1)?.disposed);
    assert.equal(savePreviewEffect.disposed,true);
    assert.equal(effects.at(-1).appearance.brightness,91);
    const latestDecision = contentPort.peer.sent.filter(message => message.type === "decision").at(-1);
    assert.equal(latestDecision.preview,false);
    assert.equal(latestDecision.resolved.appearance.brightness,91);

    stopContent();
    pageDOM.window.close();
    popup.window.close();
});

test("verified mounted save stays saved when the post-commit editor read fails", async () => {
    const tab = {id:35,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:actualPreferenceProjection(7,{useMyTheme:true}),
    }));
    const originalQuery = browser.tabs.query.bind(browser.tabs);
    let failNextQuery = false;
    browser.tabs.query = async query => {
        if (failNextQuery) { failNextQuery = false; throw new Error("post-commit editor unavailable"); }
        return originalQuery(query);
    };
    let writes = 0;
    const write = async command => {
        writes++;
        failNextQuery = true;
        return {version:command.version,operationID:command.operationID,revision:command.baseRevision + 1,
            scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",fields:{useMyTheme:true,...command.edits}};
    };
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,write);
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
    const brightness = document.querySelector("#brightness");
    brightness.value = "91";
    brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
    const save = [...document.querySelectorAll("button")].find(button => button.textContent.includes("Save to this host"));
    await waitFor(() => save.disabled === false);
    save.click();
    await waitFor(() => document.querySelector(".message").textContent.includes("current website could not be confirmed"));
    assert.equal(writes,1);
    assert.equal(document.querySelector(".host").textContent,"No confirmed website");
    assert.equal(document.querySelector("#brightness").value,"100");
    assert.equal(save.disabled,true);
    assert.match(document.querySelector(".message").textContent,/Save completed/);
    popup.window.close();
});

for (const stale of [false,true]) test(`late saved receipt settles with a ${stale ? "stale" : "current"} readback`, async () => {
    const tab = {id:51,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let revision = 7;
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:actualPreferenceProjection(revision,{useMyTheme:true,...(revision > 7 ? {brightness:91} : {})}),
    }));
    const originalQuery = browser.tabs.query.bind(browser.tabs);
    let failNextQuery = false;
    let holdNextQuery = false;
    let releaseHeldQuery;
    browser.tabs.query = async query => {
        if (failNextQuery) { failNextQuery = false; throw new Error("retry editor read unavailable"); }
        if (holdNextQuery) {
            holdNextQuery = false;
            return new Promise(resolve => { releaseHeldQuery = () => resolve(originalQuery(query)); });
        }
        return originalQuery(query);
    };
    let finishWrite;
    const writes = [];
    const write = command => {
        writes.push(clone(command));
        return new Promise(resolve => { finishWrite = () => resolve({
            version:command.version,operationID:command.operationID,revision:command.baseRevision + 1,
            scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",
            fields:{useMyTheme:true,...command.edits},
        }); });
    };
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,write);
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    try {
        await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
        const brightness = document.querySelector("#brightness");
        brightness.value = "91";
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
        await waitFor(() => button("Save to this host")?.disabled === false);
        button("Save to this host").click();
        await waitFor(() => writes.length === 1 && !!finishWrite);
        await waitFor(() => button("Retry save to this host")?.disabled === false);
        holdNextQuery = true;
        failNextQuery = true;
        button("Retry save to this host").click();
        finishWrite();
        await waitFor(() => !!releaseHeldQuery);
        await waitFor(() => document.querySelector(".message")?.textContent.includes("unresolved"));
        assert.equal(document.querySelector(".host").textContent,"No confirmed website");
        button("Retry reading current website").click();
        await waitFor(() => document.querySelector(".host").textContent === "example.test");
        assert.equal(revision,7);
        if (!stale) revision = 8;
        releaseHeldQuery();
        await waitFor(() => document.querySelector(".message")?.textContent.includes("receipt matched every edited field"));
        if (stale) {
            assert.equal(document.querySelector(".host").textContent,"No confirmed website");
            assert.equal(brightness.disabled,true);
            revision = 8;
            button("Retry reading current website").click();
            await waitFor(() => brightness.disabled === false);
        }
        assert.equal(document.querySelector(".host").textContent,"example.test");
        assert.equal(brightness.disabled,false);
        assert.equal(button("Retry save to this host"),undefined);
        brightness.value = "84";
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
        await waitFor(() => button("Save to this host").disabled === false);
        button("Save to this host").click();
        const initialOperationID = writes[0].operationID;
        await waitFor(() => popup.popupPorts[0].sent.some(message => message.action === "save" &&
            message.command.operationID !== initialOperationID));
        const nextSave = popup.popupPorts[0].sent.filter(message => message.action === "save")
            .find(message => message.command.operationID !== initialOperationID);
        assert.equal(nextSave.command.baseRevision,8);
        await waitFor(() => writes.some(command => command.operationID === nextSave.command.operationID));
    } finally {
        releaseHeldQuery?.();
        popup.window.close();
    }
});

test("mounted popup rejects activation in default scope but allows appearance saves", async () => {
    const tab = {id:36,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:actualPreferenceProjection(7,{useMyTheme:true}),
    }));
    let writes = 0;
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,async () => { writes++; return {}; });
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
    const activation = document.querySelector("#activation");
    activation.value = "off";
    activation.dispatchEvent(new popup.window.Event("change",{bubbles:true}));
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    await waitFor(() => button("Save to this host").disabled === false);
    assert.equal(button("Save as default").disabled,true);
    assert.equal(writes,0);
    popup.window.close();
});

test("late verified A receipt is reported without replacing B editor or draft", async () => {
    const tabA = {id:37,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const tabB = {id:38,incognito:false,url:"https://replacement.test/",windowId:4,active:false};
    let selectedTab = tabA;
    const {browser,connect} = popupBrowser(tabA,async (_application,message) => {
        const host = message.scopes.find(scope => scope.kind === "host")?.host ?? "example.test";
        return {version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
            projection:preferenceProjection(host)};
    });
    browser.tabs.query = async () => [{...selectedTab,active:true}];
    browser.tabs.get = async id => ({...(id === tabA.id ? tabA : tabB),active:id === selectedTab.id});
    let writeCount = 0;
    let releaseWrite;
    let markWriteStarted;
    const writeStarted = new Promise(resolve => { markWriteStarted = resolve; });
    routeDocuments(browser,evaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        command => {
            writeCount++;
            markWriteStarted();
            return new Promise(resolve => { releaseWrite = () => resolve({version:command.version,
                operationID:command.operationID,revision:command.baseRevision + 1,scope:command.target.scope,
                incarnation:command.operationID,fields:{brightness:91}}); });
        });
    for (const [tab,documentID] of [[tabA,firstDocumentID],[tabB,secondDocumentID]]) {
        const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:documentID,url:tab.url});
        receiver.name = channel;
        connect.emit(receiver);
    }
    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
    const brightness = document.querySelector("#brightness");
    const setBrightness = value => {
        brightness.value = String(value);
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
    };
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    setBrightness(91);
    await waitFor(() => button("Save to this host").disabled === false);
    button("Save to this host").click();
    await writeStarted;
    await waitFor(() => button("Retry save to this host").disabled === false);
    selectedTab = tabB;
    button("Retry save to this host").click();
    await waitFor(() => document.querySelector(".host").textContent === "replacement.test");
    setBrightness(84);
    assert.equal(brightness.value,"84");
    releaseWrite();
    await waitFor(() => document.querySelector(".message").textContent.includes("completed for the previous editor"));
    assert.equal(document.querySelector(".host").textContent,"replacement.test");
    assert.equal(brightness.value,"84");
    assert.equal(writeCount,1);
    popup.window.close();
});

test("a settled duplicate receipt cannot erase a newer same-editor draft", async () => {
    const tab = {id:40,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let projection = actualPreferenceProjection(7,{useMyTheme:true});
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:clone(projection),
    }));
    let writes = 0;
    let releaseWrite;
    let markWriteStarted;
    const writeStarted = new Promise(resolve => { markWriteStarted = resolve; });
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        command => {
            writes++;
            markWriteStarted();
            return new Promise(resolve => { releaseWrite = () => resolve({version:command.version,
                operationID:command.operationID,revision:command.baseRevision + 1,scope:command.target.scope,
                incarnation:"00000000-0000-4000-8000-000000000003",fields:{useMyTheme:true,...command.edits}}); });
        });
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
    const brightness = document.querySelector("#brightness");
    const setBrightness = value => {
        brightness.value = String(value);
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
    };
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    setBrightness(91);
    await waitFor(() => button("Save to this host").disabled === false);
    button("Save to this host").click();
    await writeStarted;
    await waitFor(() => button("Retry save to this host").disabled === false);
    const port = popup.popupPorts[0];
    const saveRequests = () => port.sent.filter(message => message.type === "popupRequest" && message.action === "save");
    const firstRequest = saveRequests()[0];
    let retryRequest;
    let delayedFirstReceipt;
    let retryReceipt;
    const deliverMessage = port.onMessage.emit.bind(port.onMessage);
    port.onMessage.emit = message => {
        if (message.requestID === firstRequest.requestID && message.status === "saved") {
            delayedFirstReceipt = message;
            return;
        }
        if (retryRequest && message.requestID === retryRequest.requestID) retryReceipt = message;
        deliverMessage(message);
    };
    projection = actualPreferenceProjection(8,{useMyTheme:true,brightness:91});
    releaseWrite();
    await waitFor(() => delayedFirstReceipt !== undefined);
    button("Retry save to this host").click();
    await waitFor(() => saveRequests().length === 2);
    retryRequest = saveRequests()[1];
    await waitFor(() => retryReceipt !== undefined);
    assert.equal(retryReceipt.status,"saved",JSON.stringify(retryReceipt));
    assert.ok(delayedFirstReceipt);
    await waitFor(() => document.querySelector(".message").textContent.includes("receipt matched every edited field"));
    assert.notEqual(retryRequest.requestID,firstRequest.requestID);
    setBrightness(84);
    assert.equal(brightness.value,"84");
    deliverMessage(delayedFirstReceipt);
    await new Promise(resolve => popup.window.setTimeout(resolve,0));
    assert.equal(document.querySelector(".host").textContent,"example.test");
    assert.equal(brightness.value,"84");
    assert.match(document.querySelector(".message").textContent,/receipt matched every edited field/);
    assert.equal(button("Save to this host").disabled,false);
    assert.equal(writes,1);
    popup.window.close();
});

test("same-editor verified receipt resolves a newer retry that could not reread the tab", async () => {
    const tab = {id:39,incognito:false,url:"https://example.test/",windowId:4,active:true};
    const {browser,connect} = popupBrowser(tab,async (_application,message) => ({
        version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",
        projection:actualPreferenceProjection(7,{useMyTheme:true}),
    }));
    const originalQuery = browser.tabs.query.bind(browser.tabs);
    let failNextQuery = false;
    browser.tabs.query = async query => {
        if (failNextQuery) { failNextQuery = false; throw new Error("transient active tab read failure"); }
        return originalQuery(query);
    };
    let writes = 0;
    let releaseWrite;
    let markWriteStarted;
    const writeStarted = new Promise(resolve => { markWriteStarted = resolve; });
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        command => {
            writes++;
            markWriteStarted();
            return new Promise(resolve => { releaseWrite = () => resolve({version:command.version,
                operationID:command.operationID,revision:command.baseRevision + 1,scope:command.target.scope,
                incarnation:"00000000-0000-4000-8000-000000000003",fields:{useMyTheme:true,...command.edits}}); });
        });
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
    const brightness = document.querySelector("#brightness");
    brightness.value = "91";
    brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    await waitFor(() => button("Save to this host").disabled === false);
    button("Save to this host").click();
    await writeStarted;
    await waitFor(() => button("Retry save to this host").disabled === false);
    failNextQuery = true;
    button("Retry save to this host").click();
    await waitFor(() => document.querySelector(".message").textContent.includes("unresolved"));
    assert.equal(document.querySelector(".host").textContent,"No confirmed website");
    assert.equal(button("Retry save to this host").disabled,false);
    releaseWrite();
    await waitFor(() => !document.querySelector(".message").textContent.includes("unresolved"));
    assert.match(document.querySelector(".message").textContent,/receipt matched every edited field/,document.querySelector(".message").textContent);
    assert.equal(document.querySelector(".host").textContent,"No confirmed website");
    assert.equal(button("Retry save to this host"),undefined);
    assert.equal(writes,1);
    brightness.value = "84";
    brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
    await Promise.resolve();
    assert.equal(document.querySelector(".host").textContent,"No confirmed website");
    assert.equal(button("Save to this host").disabled,true);
    assert.equal(writes,1);
    button("Discard").click();
    await waitFor(() => document.querySelector(".message").textContent === "Draft preview cleared.");
    assert.equal(document.querySelector(".host").textContent,"example.test");
    brightness.value = "84";
    brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
    await waitFor(() => button("Save to this host").disabled === false);
    popup.window.close();
});

test("an older mounted read cannot roll back a newer same-editor save revision", async () => {
    const tab = {id:52,incognito:false,url:"https://example.test/",windowId:4,active:true};
    let revision = 7;
    const {browser,connect} = popupBrowser(tab,async (_application,message) => {
        const projection = actualPreferenceProjection(revision,{useMyTheme:true,...(revision > 7 ? {brightness:91} : {})});
        return {version:1,requestID:message.requestID,operation:"readCommittedAppearance",status:"success",projection};
    });
    const originalQuery = browser.tabs.query.bind(browser.tabs);
    let failNextQuery = false;
    browser.tabs.query = async query => {
        if (failNextQuery) { failNextQuery = false; throw new Error("temporary tab read failure"); }
        return originalQuery(query);
    };
    let writes = 0;
    let finishFirstWrite;
    routeDocuments(browser,realEvaluate,async () => ({status:"valid",evidence:{validity:{kind:"nonExpiring"}}}),undefined,
        command => {
            writes++;
            if (writes === 1) return new Promise(resolve => {
                finishFirstWrite = () => {
                    revision = command.baseRevision + 1;
                    resolve({version:command.version,operationID:command.operationID,revision,
                        scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",
                        fields:{useMyTheme:true,...command.edits}});
                };
            });
            revision = command.baseRevision + 1;
            return Promise.resolve({version:command.version,operationID:command.operationID,revision,
                scope:command.target.scope,incarnation:"00000000-0000-4000-8000-000000000003",
                fields:{useMyTheme:true,...command.edits}});
        });
    const receiver = new PopupPort({id:"extension.test",tab,frameId:0,documentId:firstDocumentID,url:tab.url});
    receiver.name = channel;
    connect.emit(receiver);
    let id = 0;
    const popup = await popupDOM(connect,() => `00000000-0000-4000-8000-${String(++id).padStart(12,"0")}`);
    const document = popup.window.document;
    const button = label => [...document.querySelectorAll("button")].find(item => item.textContent.includes(label));
    let port;
    const requests = () => port.sent.filter(message => message.type === "popupRequest");
    let delayedReadResponse;
    let holdNextReadResponse = false;
    let deliverMessage;
    try {
        await waitFor(() => document.querySelector(".host")?.textContent === "example.test");
        port = popup.popupPorts[0];
        deliverMessage = port.onMessage.emit.bind(port.onMessage);
        port.onMessage.emit = message => {
            if (holdNextReadResponse && message.type === "popupResponse" && message.status === "ready") {
                holdNextReadResponse = false;
                delayedReadResponse = message;
                return;
            }
            deliverMessage(message);
        };
        const brightness = document.querySelector("#brightness");
        brightness.value = "91";
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
        await waitFor(() => button("Save to this host")?.disabled === false);
        button("Save to this host").click();
        await waitFor(() => writes === 1 && !!finishFirstWrite);
        failNextQuery = true;
        button("Retry save to this host").click();
        await waitFor(() => document.querySelector(".message")?.textContent.includes("receipt is unresolved"));
        assert.equal(document.querySelector(".host").textContent,"No confirmed website");

        holdNextReadResponse = true;
        button("Retry reading current website").click();
        await waitFor(() => delayedReadResponse !== undefined);
        const readRequest = requests().filter(message => message.action === "read").at(-1);
        assert.ok(readRequest);
        assert.equal(delayedReadResponse.requestID,readRequest.requestID);
        const saveRequests = requests().filter(message => message.action === "save");
        assert.equal(saveRequests.length,2);
        assert.equal(writes,1);
        finishFirstWrite();
        await waitFor(() => port.peer.sent.some(message => message.requestID === saveRequests[0].requestID && message.status === "saved"));
        const savedResponse = port.peer.sent.find(message => message.requestID === saveRequests[0].requestID);
        assert.equal(savedResponse.state.revision,8,JSON.stringify(savedResponse));
        assert.equal(delayedReadResponse.state.revision,7,JSON.stringify(delayedReadResponse));
        await waitFor(() => document.querySelector(".message")?.textContent.includes("receipt matched every edited field"));
        assert.equal(document.querySelector(".host").textContent,"No confirmed website");
        assert.equal(brightness.value,"91");

        assert.ok(port.peer.sent.some(message => message.requestID === readRequest.requestID));
        deliverMessage(delayedReadResponse);
        await new Promise(resolve => popup.window.setTimeout(resolve,0));
        assert.equal(document.querySelector(".host").textContent,"No confirmed website");
        assert.equal(document.querySelector(".message").textContent,
            "This website status is out of date. Retry reading current website to confirm the latest settings.");
        assert.equal(button("Retry reading current website")?.disabled,false);
        assert.equal(button("Save to this host").disabled,true);
        button("Retry reading current website").click();
        await waitFor(() => document.querySelector(".host").textContent === "example.test");
        brightness.value = "84";
        brightness.dispatchEvent(new popup.window.Event("input",{bubbles:true}));
        await waitFor(() => button("Save to this host")?.disabled === false);
        button("Save to this host").click();
        await waitFor(() => requests().filter(message => message.action === "save").length === 3);
        const nextSave = requests().filter(message => message.action === "save")[2];
        assert.notEqual(nextSave.command.operationID,saveRequests[0].command.operationID);
        assert.equal(nextSave.command.baseRevision,8);
        await waitFor(() => writes === 2);
    } finally {
        finishFirstWrite?.();
        popup.window.close();
    }
});
