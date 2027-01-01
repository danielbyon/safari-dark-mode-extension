import { readCommittedAppearance, type Evaluate } from "./committed-appearance.ts";
import type { NativeMessagingRuntime } from "./native-messages.ts";
import type { AccessResult } from "./shared/activation.ts";
import type { ReceiverAddress } from "./shared/receiver-address.ts";
import {
    commitDraft, isSaveCommand, matchesSavedFields, popupChannel, sameSaveCommand, samePopupEditor,
    isPopupBinding, samePopupBinding, type PopupBinding, type PopupRequest, type PopupResponse, type PopupState,
    type SaveCommand, type SaveOutcome, type SaveReceipt, type TemporaryActivationStore,
} from "./popup-session.ts";

interface EventSource<T extends unknown[]> { addListener(listener: (...args:T) => void): void }
interface Tab { id?:number; incognito?:boolean; url?:string; windowId?:number; active?:boolean }
export interface Port {
    name:string;
    sender?:{id?:string; tab?:Tab; frameId?:number; documentId?:string; url?:string};
    onMessage:EventSource<[Wire]>;
    onDisconnect:EventSource<[]>;
    postMessage(message:Wire):void;
    disconnect():void;
}
export interface Browser {
    runtime:NativeMessagingRuntime & {onConnect:EventSource<[Port]>; getURL(path:string):string};
    tabs:{
        get(id:number):Promise<Tab>;
        query(query:Record<string,unknown>):Promise<Tab[]>;
        onActivated:EventSource<[{tabId:number; windowId:number}]>;
        onUpdated:EventSource<[number,{url?:string; status?:string}]>;
        onRemoved:EventSource<[number]>;
    };
    windows?:{onFocusChanged:EventSource<[number]>};
    permissions:{
        contains(query:{origins:string[]}):Promise<boolean>;
        onRemoved:EventSource<[]>;
        onAdded:EventSource<[]>;
    };
    storage?:{session?:{
        get(key:string):Promise<Record<string,unknown>>;
        set(values:Record<string,unknown>):Promise<void>;
        remove(key:string):Promise<void>;
    }};
}
export type Binding = {
    recipient:ReceiverAddress; topDocument:string; navigation:number;
    generation:number; url:string; topLevelURL:string;
};
export type Wire =
    | {type:"refresh" | "invalidate" | "checkLocation"}
    | {type:"location"; observed:string}
    | {type:"start"; binding:Binding}
    | {type:"decision"; paused:false; generation:number; resolved:unknown; access:AccessResult;
        editor?:string; preview?:boolean; temporaryActivation?:boolean}
    | {type:"resource"; generation:number; key:number; url:string}
    | {type:"grant"; generation:number; key:number; granted:boolean}
    | PopupRequest
    | PopupResponse;

type Frame = {port:Port; recipient:ReceiverAddress; url:string};
type PagePreview = {editor:string; baseRevision:number; scope:Record<string,unknown>; edits:Record<string,unknown>};
type PagePendingSave = {editor:string;binding:PopupBinding;command:SaveCommand;preview?:PagePreview};
type PageSaveOperation = {
    binding:PopupBinding;command:SaveCommand;promise:Promise<SaveOutcome>;preview?:PagePreview;receiptRevision?:number;
};
type Page = {
    frames:Map<number,Frame>; top:Frame; generation:number; revision:number;
    locationPending:boolean; queued:boolean; active:boolean; navigation:number; windowId?:number;
    preview?:PagePreview;
    // Keep in-flight saves and the newest verified receipt on the live document for popup retries.
    saveOperations:Map<string,PageSaveOperation>;
    pendingSave?:PagePendingSave;
};
export const channel = "appearance-v1";

function website(value?:string): value is string {
    if (!value) return false;
    try {
        const url = new URL(value);
        return ["https:", "http:"].includes(url.protocol) && !url.username && !url.password;
    } catch { return false; }
}

function record(value:unknown): value is Record<string,unknown> {
    return !!value && typeof value === "object" && !Array.isArray(value);
}

function send(frame:Frame, message:Wire) {
    try { frame.port.postMessage(message); }
    catch { frame.port.disconnect(); }
}

/** Safari identifies the document. A connection ID only distinguishes ports. */
export function routeDocuments(
    browser:Browser,
    evaluate:Evaluate,
    access:()=>Promise<AccessResult>,
    temporary?:TemporaryActivationStore,
    writePreference?:(command:SaveCommand)=>Promise<unknown>,
    readPausedEverywhere?:()=>Promise<boolean|null>,
) {
    const pages = new Map<number,Page>();
    const epoch = crypto.randomUUID();
    let navigation = 0;
    let permissionGeneration = 0;
    let selectionGeneration = 0;
    let selectedWindowId:number|undefined;
    const tabLifecycles = new Map<number,number>();
    const advanceTabLifecycle = (tab:number) => tabLifecycles.set(tab,(tabLifecycles.get(tab) ?? 0) + 1);
    const granted = async (address:string) => website(address) &&
        await browser.permissions.contains({origins:[`${new URL(address).origin}/*`]}) === true;

    function invalidate(page:Page) {
        page.generation++;
        for (const frame of page.frames.values()) send(frame,{type:"invalidate"});
    }
    function retire(page:Page) {
        if (pages.get(page.top.recipient.tab) !== page) return;
        advanceTabLifecycle(page.top.recipient.tab);
        pages.delete(page.top.recipient.tab);
        invalidate(page);
        for (const frame of page.frames.values()) frame.port.disconnect();
        page.frames.clear();
    }

    async function refresh(page:Page) {
        const {top, generation} = page;
        const {tab, privateBrowsing} = top.recipient;
        const current = () => pages.get(tab) === page && generation === page.generation;
        async function bound() {
            const latest = await browser.tabs.get(tab);
            return current() && latest.id === tab && latest.incognito === privateBrowsing &&
                latest.url === top.url && await granted(top.url) && current();
        }
        try {
            if (!await bound()) throw new Error("unbound");
            function start(frame:Frame) {
                send(frame,{type:"start", binding:{
                    recipient:frame.recipient, url:frame.url, generation,
                    topDocument:top.recipient.document, topLevelURL:top.url, navigation:page.navigation,
                }});
            }
            start(top);
            if (!current()) return;
            const evidence = await access();
            if (!current()) return;
            const validity = evidence.evidence?.validity;
            const valid = () => evidence.status === "valid" && (validity?.kind === "nonExpiring" ||
                (validity?.kind === "finite" && Number.isFinite(validity.validUntil) && Date.now() < validity.validUntil));
            if (!valid()) throw new Error("access-unavailable");
            const read = await readCommittedAppearance(browser.runtime, evaluate, top.url, crypto.randomUUID());
            if (!current()) return;
            if (read.paused || read.revision < page.revision || !await bound()) throw new Error("ineligible");
            page.revision = read.revision;
            const preview = page.preview;
            const resolved = preview ? evaluate({
                op:"render", source:"committed", url:top.url, saved:read.saved,
                draft:{scope:preview.scope, edits:preview.edits},
            }) : read.resolved;
            await temporary?.ready;
            if (!current()) return;
            const temporaryActivation = temporary?.read(tab, privateBrowsing, new URL(top.url).hostname);
            // The binding itself contains the top URL. Delay child bindings
            // until both grants are current, without blocking the top frame.
            await Promise.all([...page.frames.values()].map(async frame => {
                const attached = () => current() && page.frames.get(frame.recipient.frame) === frame;
                if (frame !== top) {
                    if (!await granted(frame.url).catch(() => false) || !attached()) return;
                    if (!await bound()) throw new Error("unbound");
                    if (!attached() || !valid()) return;
                    start(frame);
                }
                if (attached() && valid()) {
                    send(frame,{type:"decision", paused:false, generation, access:evidence, resolved,
                        editor:preview?.editor, preview:!!preview, temporaryActivation});
                }
            }));
        } catch {
            if (current()) invalidate(page);
        }
    }

    // Coalesce a burst of lifecycle notifications. There is no preference clock:
    // unseen changes can remain stale until a new transition or a page reload.
    function schedule(page?:Page) {
        if (!page || page.queued) return;
        page.queued = true;
        invalidate(page);
        const generation = page.generation;
        queueMicrotask(() => {
            if (generation !== page.generation) return;
            page.queued = false;
            if (pages.get(page.top.recipient.tab) !== page) return;
            // After an inconclusive lookup, a new lifecycle event may ask the
            // document again. Never refresh using an unconfirmed address.
            if (page.locationPending) send(page.top,{type:"checkLocation"});
            else void refresh(page);
        });
    }

    function scheduleCurrentHostPage(binding:PopupBinding) {
        if (binding.host === null) return;
        const page = pages.get(binding.tab);
        if (page && page.top.recipient.privateBrowsing === binding.privateBrowsing &&
            new URL(page.top.url).hostname === binding.host) schedule(page);
    }

    /** Reads one active tab and binds any website state to its current authority generations. */
    async function activePopupState(saved?:{
        binding:PopupBinding; command:SaveCommand; receipt:SaveReceipt;
    }): Promise<PopupState | undefined> {
        const permissionAtStart = permissionGeneration;
        const selectionAtStart = selectionGeneration;
        let candidates:Tab[];
        try { candidates = await browser.tabs.query({active:true,currentWindow:true}); }
        catch { return; }
        if (!Array.isArray(candidates) || candidates.length !== 1) return;
        const selected = candidates[0];
        if (!selected || !Number.isSafeInteger(selected.id) || (selected.id as number) < 0 ||
            selected.active === false || typeof selected.incognito !== "boolean") return;
        const tab = selected.id as number;
        const selectedURL = selected.url;
        const selectedWindow = selected.windowId;
        let latest:Tab;
        try { latest = await browser.tabs.get(tab); }
        catch { return; }
        if (latest.id !== tab || latest.active === false || latest.incognito !== selected.incognito ||
            latest.url !== selectedURL || (selectedWindow !== undefined && latest.windowId !== selectedWindow) ||
            (latest.url !== undefined && typeof latest.url !== "string")) return;

        const lifecycleAtStart = tabLifecycles.get(tab) ?? 0;
        const generationsCurrent = () => permissionGeneration === permissionAtStart &&
            selectionGeneration === selectionAtStart && (tabLifecycles.get(tab) ?? 0) === lifecycleAtStart;
        const stillSelected = async () => {
            const [activeTabs,currentTab] = await Promise.all([
                browser.tabs.query({active:true,currentWindow:true}),browser.tabs.get(tab),
            ]);
            return Array.isArray(activeTabs) && activeTabs.length === 1 && activeTabs[0]?.id === tab &&
                currentTab.id === tab && currentTab.active !== false && currentTab.incognito === selected.incognito &&
                currentTab.url === selectedURL &&
                (selectedWindow === undefined || currentTab.windowId === selectedWindow) ? currentTab : undefined;
        };

        if (!website(latest.url)) {
            let paused: boolean | null = null;
            try { paused = await readPausedEverywhere?.() ?? null; } catch { paused = null; }
            let current:Tab | undefined;
            try { current = await stillSelected(); } catch { return; }
            if (!current || !generationsCurrent() || pages.has(tab)) return;
            const binding:PopupBinding = {
                tab,profile:null,session:temporary?.sessionID ?? null,
                permissionGeneration,selectionGeneration,lifecycleGeneration:lifecycleAtStart,
                revision:null,expectedHost:null,expectedDefault:null,privateBrowsing:selected.incognito,
                host:null,url:null,document:null,receiver:null,navigation:null,
            };
            return {
                binding,storageAvailable:temporary?.available() === true,temporaryActivation:null,
                permission:"unknown",access:{status:"unknown"},paused,revision:null,savedActivation:null,
                activationScope:null,brightness:null,brightnessScope:null,expectedHost:null,expectedDefault:null,
                saveAvailable:false,previewAvailable:false,previewActive:false,
            };
        }

        const pageAtStart = pages.get(tab);
        const pageGenerationAtStart = pageAtStart?.generation;
        const topAtStart = pageAtStart ? {
            frame:pageAtStart.top,
            url:pageAtStart.top.url,
            document:pageAtStart.top.recipient.document,
            receiver:pageAtStart.top.recipient.connection,
            navigation:pageAtStart.navigation,
        } : undefined;
        let nativeAccess:AccessResult = {status:"unknown"};
        const [,read,accessResult] = await Promise.all([
            granted(latest.url).then(value => value ? "granted" : "denied" as const).catch(() => "unknown" as const),
            readCommittedAppearance(browser.runtime,evaluate,latest.url,crypto.randomUUID()).catch(() => undefined),
            access().catch(() => ({status:"unknown"} as AccessResult)),
        ]);
        nativeAccess = accessResult;
        await temporary?.ready;

        let currentTab:Tab | undefined;
        try { currentTab = await stillSelected(); } catch { return; }
        if (currentTab && generationsCurrent()) selectedWindowId = selectedWindow;
        // Committing schedules a renderer refresh independently of readback. Only a
        // receipt-bound read may cross that refresh on the exact same document.
        const stillBound = () => generationsCurrent() && pages.get(tab) === pageAtStart &&
            (!topAtStart || (pageAtStart?.top === topAtStart.frame && pageAtStart.top.url === topAtStart.url &&
                pageAtStart.top.recipient.document === topAtStart.document &&
                pageAtStart.top.recipient.connection === topAtStart.receiver &&
                pageAtStart.navigation === topAtStart.navigation && !pageAtStart.locationPending &&
                (pageAtStart.generation === pageGenerationAtStart || (saved &&
                    saved.binding.receiver === topAtStart.receiver && saved.binding.navigation === topAtStart.navigation))));
        if (!currentTab || !website(currentTab.url) || !stillBound()) return;

        const permission:PopupState["permission"] = await granted(selectedURL as string)
            .then(value => value ? "granted" as const : "denied" as const).catch(() => "unknown" as const);
        if (!stillBound()) return;

        const currentURL = currentTab.url as string;
        const host = new URL(currentURL).hostname;
        const attached = pageAtStart && pageAtStart.top.recipient.privateBrowsing === currentTab.incognito &&
            pageAtStart.top.url === currentTab.url &&
            (currentTab.windowId === undefined || pageAtStart.windowId === undefined || pageAtStart.windowId === currentTab.windowId)
            ? pageAtStart : undefined;
        const hostRecord = read?.saved.records.find(row => row.scope.kind === "host" && row.scope.host === host);
        const defaultRecord = read?.saved.records.find(row => row.scope.kind === "global");
        const resolved = record(read?.resolved) ? read.resolved : undefined;
        const appearance = record(resolved?.appearance) ? resolved.appearance : undefined;
        const sources = record(resolved?.sources) ? resolved.sources : undefined;
        const validity = nativeAccess.evidence?.validity;
        const accessValid = nativeAccess.status === "valid" && (validity?.kind === "nonExpiring" ||
            (validity?.kind === "finite" && Number.isFinite(validity.validUntil) && Date.now() < validity.validUntil));
        const binding:PopupBinding = {
            tab,
            profile:attached?.top.recipient.profile ?? null,
            session:temporary?.sessionID ?? null,
            permissionGeneration,
            selectionGeneration,
            lifecycleGeneration:lifecycleAtStart,
            revision:read?.revision ?? null,
            expectedHost:typeof hostRecord?.incarnation === "string" ? hostRecord.incarnation : null,
            expectedDefault:typeof defaultRecord?.incarnation === "string" ? defaultRecord.incarnation : null,
            privateBrowsing:selected.incognito,
            host,
            url:currentURL,
            document:attached?.top.recipient.document ?? null,
            receiver:attached?.top.recipient.connection ?? null,
            navigation:attached?.navigation ?? null,
        };
        // A receipt proves the commit independently of this subsequent read.
        // A newer projection may already contain another editor's changes.
        if (saved && samePopupEditor(saved.binding,binding)) {
            if (!read || read.revision < saved.receipt.revision || (attached && read.revision < attached.revision)) return;
            if (read.revision === saved.receipt.revision) {
                const row = saved.command.target.scope.kind === "global" ? defaultRecord : hostRecord;
                if (!row || row.incarnation !== saved.receipt.incarnation ||
                    !matchesSavedFields(saved.command,row.fields)) return;
            }
        }
        return {
            binding,
            storageAvailable:temporary?.available() === true,
            temporaryActivation:temporary?.read(tab,selected.incognito,host) ?? null,
            permission,
            access:nativeAccess,
            paused:read?.paused ?? null,
            revision:read?.revision ?? null,
            savedActivation:typeof resolved?.activation === "string" ? resolved.activation : null,
            activationScope:record(sources?.activation) ? sources.activation : null,
            brightness:typeof appearance?.brightness === "number" &&
                Number.isFinite(appearance.brightness) ? appearance.brightness : null,
            brightnessScope:record(sources?.brightness) ? sources.brightness : null,
            expectedHost:typeof hostRecord?.incarnation === "string" ? hostRecord.incarnation : null,
            expectedDefault:typeof defaultRecord?.incarnation === "string" ? defaultRecord.incarnation : null,
            saveAvailable:typeof writePreference === "function" && permission === "granted" && !!attached,
            previewAvailable:!!attached && permission === "granted" && accessValid && read?.paused === false,
            previewActive:!!attached?.preview,
        };
    }

    function validEdits(value:unknown): value is Record<string,unknown> {
        if (!record(value)) return false;
        const keys = Object.keys(value);
        return keys.length > 0 && keys.length <= 2 && keys.every(key => key === "activation" || key === "brightness") &&
            (value.activation === undefined || value.activation === null ||
                ["on","off","follow-system"].includes(value.activation as string)) &&
            (value.brightness === undefined || value.brightness === null || (typeof value.brightness === "number" &&
                Number.isFinite(value.brightness) && value.brightness >= 0 && value.brightness <= 200));
    }

    function validPreviewEdits(value:unknown): value is Record<string,unknown> {
        return validEdits(value) && Object.keys(value).every(key => key === "brightness");
    }

    function validPopupRequest(value:unknown): value is PopupRequest {
        if (!record(value) || value.type !== "popupRequest" ||
            typeof value.requestID !== "string" ||
            !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value.requestID) ||
            !["read","temporary","restore","preview","discard","save"].includes(value.action as string)) return false;
        const fields = Object.keys(value);
        if (value.action === "read") return fields.length === 3;
        if (!isPopupBinding(value.binding)) return false;
        if (value.action === "temporary") return fields.length === 5 && typeof value.active === "boolean";
        if (value.action === "preview") return fields.length === 5 && validPreviewEdits(value.edits);
        if (value.action === "save") return fields.length === 7 && validEdits(value.edits) &&
            (value.destination === "host" || value.destination === "default") && isSaveCommand(value.command) &&
            JSON.stringify(value.command.edits) === JSON.stringify(value.edits) &&
            (value.destination === "host"
                ? JSON.stringify(value.command.target.scope) === JSON.stringify({kind:"host",host:value.binding.host})
                : !Object.hasOwn(value.edits,"activation") &&
                    JSON.stringify(value.command.target.scope) === JSON.stringify({kind:"global"}));
        return fields.length === 4;
    }

    /** Accepts popup commands only from the packaged popup and a still-current tab binding. */
    function routePopup(port:Port) {
        if (port.name !== popupChannel) return;
        const sender = port.sender;
        const popupURL = browser.runtime.getURL("Generated/popup.html");
        if (!sender || sender.id !== browser.runtime.id || sender.url !== popupURL || sender.tab) return port.disconnect();
        const editor = crypto.randomUUID();
        const requests = new Set<string>();
        const seenRequestIDs = new Set<string>();
        let closed = false;
        function reply(requestID:string, status:PopupResponse["status"], state?:PopupState, receiptRevision?:number) {
            if (closed) return;
            try { port.postMessage({type:"popupResponse",requestID,status,state,receiptRevision}); }
            catch { closed = true; port.disconnect(); }
        }
        function releaseEditor() {
            for (const page of pages.values()) {
                // A replacement popup has no draft or command to retry. An already
                // admitted write can still settle in the document's operation map.
                if (page.pendingSave?.editor === editor) page.pendingSave = undefined;
                if (page.preview?.editor === editor) {
                    page.preview = undefined;
                    schedule(page);
                }
            }
        }
        port.onDisconnect.addListener(() => { closed = true; releaseEditor(); });
        port.onMessage.addListener((value:unknown) => {
            if (!validPopupRequest(value)) {
                if (record(value) && value.type === "popupRequest" && typeof value.requestID === "string" &&
                    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value.requestID))
                    reply(value.requestID,"invalid");
                return;
            }
            if (requests.has(value.requestID) || seenRequestIDs.has(value.requestID)) {
                reply(value.requestID,"invalid");
                return;
            }
            requests.add(value.requestID);
            seenRequestIDs.add(value.requestID);
            void (async () => {
                try {
                    if (value.action === "read") {
                        const state = await activePopupState();
                        reply(value.requestID,state ? "ready" : "unavailable",state);
                        return;
                    }
                    const state = await activePopupState();
                    if (closed) return;
                    const bindingMatches = value.action === "save"
                        ? !!state && samePopupEditor(value.binding,state.binding)
                        : state && samePopupBinding(value.binding,state.binding);
                    if (!state || !bindingMatches) {
                        reply(value.requestID,"unavailable",state);
                        return;
                    }
                    const page = pages.get(state.binding.tab);
                    const hasReceiver = !!page && state.binding.receiver !== null &&
                        page.top.recipient.connection === state.binding.receiver &&
                        page.top.recipient.document === state.binding.document && page.navigation === state.binding.navigation;
                    if (value.action === "temporary" || value.action === "restore") {
                        if (!temporary || !state.storageAvailable || state.permission !== "granted" ||
                            state.binding.host === null || !hasReceiver) {
                            reply(value.requestID,"unavailable",state);
                            return;
                        }
                        const {tab,privateBrowsing,host} = state.binding;
                        const changed = value.action === "temporary"
                            ? await temporary.set(tab,privateBrowsing,host,value.active === true)
                            : await temporary.restore(tab,privateBrowsing);
                        if (closed) return;
                        const current = await activePopupState();
                        if (changed) scheduleCurrentHostPage(state.binding);
                        reply(value.requestID,changed && current && samePopupBinding(state.binding,current.binding) ? "ready" : "unavailable",current);
                        return;
                    }
                    if (value.action === "preview") {
                        if (!state.previewAvailable || !page || !hasReceiver) {
                            reply(value.requestID,"unavailable",state);
                            return;
                        }
                        if (state.revision === null) {
                            reply(value.requestID,"unavailable",state);
                            return;
                        }
                        page.preview = {
                            editor,baseRevision:state.revision,scope:{kind:"host",host:state.binding.host},edits:{...value.edits},
                        };
                        schedule(page);
                        reply(value.requestID,"ready",{...state,previewActive:true});
                        return;
                    }
                    if (value.action === "discard") {
                        if (page?.preview?.editor === editor) {
                            page.preview = undefined;
                            schedule(page);
                        }
                        reply(value.requestID,"ready",{...state,previewActive:!!page?.preview});
                        return;
                    }
                    if (value.action === "save") {
                        const command = value.command;
                        if (!writePreference || state.permission !== "granted") {
                            reply(value.requestID,"unavailable",state);
                            return;
                        }
                        if (state.revision === null) {
                            reply(value.requestID,"unavailable",state);
                            return;
                        }
                        if (!command || !hasReceiver) {
                            reply(value.requestID,"invalid",state);
                            return;
                        }
                        if (!page) {
                            reply(value.requestID,"unavailable",state);
                            return;
                        }
                        const target = value.destination === "host"
                            ? {scope:{kind:"host",host:state.binding.host},expected:state.expectedHost}
                            : {scope:{kind:"global"},expected:state.expectedDefault};
                        let operation = page.saveOperations.get(command.operationID);
                        if (operation && !sameSaveCommand(operation.command,command)) {
                            reply(value.requestID,"invalid",state);
                            return;
                        }
                        if (operation && !samePopupEditor(operation.binding,state.binding)) {
                            reply(value.requestID,"unavailable",state);
                            return;
                        }
                        let retryingPending = false;
                        let pendingPreview:PagePreview|undefined;
                        if (page.pendingSave) {
                            if (samePopupEditor(page.pendingSave.binding,state.binding)) {
                                if (!sameSaveCommand(page.pendingSave.command,command)) {
                                    reply(value.requestID,"unavailable",state);
                                    return;
                                }
                                retryingPending = true;
                                pendingPreview = page.pendingSave.preview;
                            } else if (!operation) page.pendingSave = undefined;
                        }
                        if (!operation) {
                            if (!retryingPending && (command.baseRevision !== state.revision ||
                                command.baseRevision < page.revision ||
                                JSON.stringify(command.target.scope) !== JSON.stringify(target.scope) ||
                                command.target.expected !== target.expected)) {
                                reply(value.requestID,"invalid",state);
                                return;
                            }
                            const preview = retryingPending ? pendingPreview :
                                page.preview?.editor === editor ? page.preview : undefined;
                            const promise = commitDraft(command,writePreference);
                            const createdOperation:PageSaveOperation = {binding:state.binding,command,promise,preview};
                            operation = createdOperation;
                            page.pendingSave = {editor,binding:state.binding,command,preview};
                            page.saveOperations.set(command.operationID,createdOperation);
                            void promise.then(outcome => {
                                if (page.saveOperations.get(command.operationID) !== createdOperation) return;
                                if (outcome.status !== "saved") {
                                    page.saveOperations.delete(command.operationID);
                                    if (outcome.status === "rejected" && page.pendingSave &&
                                        samePopupEditor(page.pendingSave.binding,createdOperation.binding) &&
                                        sameSaveCommand(page.pendingSave.command,createdOperation.command)) {
                                        page.pendingSave = undefined;
                                    }
                                    return;
                                }
                                createdOperation.receiptRevision = outcome.receipt.revision;
                                page.revision = Math.max(page.revision,outcome.receipt.revision);
                                const preview = createdOperation.preview;
                                if (preview && page.preview === preview) page.preview = undefined;
                                createdOperation.preview = undefined;
                                if (page.pendingSave && samePopupEditor(page.pendingSave.binding,createdOperation.binding) &&
                                    sameSaveCommand(page.pendingSave.command,createdOperation.command)) page.pendingSave = undefined;
                                for (const [operationID,cached] of page.saveOperations) {
                                    if (cached !== createdOperation && cached.receiptRevision !== undefined &&
                                        cached.receiptRevision <= outcome.receipt.revision) {
                                        page.saveOperations.delete(operationID);
                                    }
                                }
                                if ([...page.saveOperations.values()].some(cached => cached !== createdOperation &&
                                    cached.receiptRevision !== undefined &&
                                    cached.receiptRevision > outcome.receipt.revision)) {
                                    page.saveOperations.delete(command.operationID);
                                }
                                // Never hold a live preview open on a stalled popup read.
                                scheduleCurrentHostPage(createdOperation.binding);
                            });
                        }
                        const outcome = await operation.promise;
                        if (outcome.status !== "saved") {
                            if (closed) return;
                            const current = await activePopupState().catch(() => undefined);
                            reply(value.requestID,outcome.status,current);
                            return;
                        }
                        if (closed) return;
                        const current = await activePopupState({binding:operation.binding,command,receipt:outcome.receipt})
                            .catch(() => undefined);
                        reply(value.requestID,"saved",current,outcome.receipt.revision);
                    }
                } catch {
                    reply(value.requestID,"unavailable");
                } finally {
                    requests.delete(value.requestID);
                }
            })();
        });
    }
    browser.runtime.onConnect.addListener(routePopup);

    // Either side can observe a same-document transition first. The isolated
    // document can veto an old address, but only tabs.get supplies the new key.
    async function reconcileLocation(page:Page, observed:string) {
        const {top} = page;
        // A pending navigation already retired the last binding. Returning to
        // that same URL must supersede the lookup and establish a new binding.
        if (!page.locationPending && observed === top.url) return;
        page.preview = undefined;
        page.locationPending = true;
        page.queued = false;
        advanceTabLifecycle(top.recipient.tab);
        invalidate(page);
        const generation = page.generation;
        const {tab, privateBrowsing} = top.recipient;
        let latest:Tab;
        try { latest = await browser.tabs.get(tab); }
        catch { return; }
        if (pages.get(tab) !== page || generation !== page.generation ||
            latest?.id !== tab || latest.incognito !== privateBrowsing ||
            !website(latest.url) || latest.url !== observed ||
            new URL(latest.url).origin !== new URL(top.url).origin) return;
        page.locationPending = false;
        top.url = latest.url;
        page.navigation = ++navigation;
        schedule(page);
    }

    // A live document can have only one receiver. Preserve Safari's spelling
    // for delivery, but compare UUIDs independently of letter case.
    function availableDocument(id:unknown): id is string {
        if (typeof id !== "string" || !/^[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(id) ||
            id === "00000000-0000-0000-0000-000000000000") return false;
        const key = id.toLowerCase();
        for (const page of pages.values()) {
            for (const frame of page.frames.values()) {
                if (frame.recipient.document.toLowerCase() === key) return false;
            }
        }
        return true;
    }

    browser.runtime.onConnect.addListener(port => {
        const sender = port.sender;
        const tab = sender?.tab?.id;
        const frame = sender?.frameId;
        const privateBrowsing = sender?.tab?.incognito;
        if (port.name !== channel) return;
        if (!sender || sender.id !== browser.runtime.id ||
            tab === undefined || !Number.isSafeInteger(tab) || tab < 0 ||
            frame === undefined || !Number.isSafeInteger(frame) || frame < 0 ||
            typeof privateBrowsing !== "boolean" || !website(sender.url)) return port.disconnect();
        const prior = pages.get(tab);
        if ((prior && prior.top.recipient.privateBrowsing !== privateBrowsing) ||
            (frame !== 0 && !prior) || sender.tab?.url !== (frame === 0 ? sender.url : prior?.top.url)) {
            return port.disconnect();
        }
        // An ambiguous replacement retires only its authenticated slot.
        // A top-level replacement also invalidates every dependent child.
        if (!availableDocument(sender.documentId)) {
            if (prior && frame === 0) retire(prior);
            else if (prior) {
                const previous = prior.frames.get(frame);
                prior.frames.delete(frame);
                previous?.port.disconnect();
            }
            return port.disconnect();
        }
        const item = {port, url:sender.url, recipient:{
            tab, frame, privateBrowsing, profile:epoch, connection:crypto.randomUUID(), document:sender.documentId,
        }};
        if (!frame) {
            if (prior) retire(prior);
            advanceTabLifecycle(tab);
            pages.set(tab,{top:item, frames:new Map(), generation:0, revision:-1,
                    locationPending:false, queued:false, active:sender.tab?.active === true, navigation:++navigation,
                    windowId:sender.tab?.windowId,saveOperations:new Map()});
        }
        const page = pages.get(tab);
        if (!page) return port.disconnect();
        const previous = page.frames.get(frame);
        page.frames.set(frame,item);
        previous?.port.disconnect();
        const current = () => pages.get(tab) === page && page.frames.get(frame) === item;
        port.onDisconnect.addListener(() => {
            if (!current()) return;
            if (!frame) retire(page);
            else page.frames.delete(frame);
        });
        port.onMessage.addListener(message => {
            if (!current()) return;
            if (message?.type === "refresh") schedule(page);
            if (message?.type === "location" && item === page.top) {
                void reconcileLocation(page,message.observed);
            }
            if (message?.type === "resource" && message.generation === page.generation) {
                const {key, generation} = message;
                void granted(message.url).catch(() => false).then(allowed => {
                    if (current() && generation === page.generation) send(item,{type:"grant",key,generation,granted:allowed});
                });
            }
        });
        schedule(page);
    });
    browser.tabs.onRemoved.addListener(tab => {
        advanceTabLifecycle(tab);
        const page = pages.get(tab);
        if (page) retire(page);
        void temporary?.closeTab(tab);
    });
    browser.tabs.onUpdated.addListener((tab,change) => {
        if (change.url || change.status === "loading" || change.status === "complete") advanceTabLifecycle(tab);
        if (change.url) void temporary?.observeLocation(tab,change.url);
        const page = pages.get(tab);
        if (!page) return;
        if (change.url && change.url !== page.top.url) page.preview = undefined;
        if (change.status === "complete") page.preview = undefined;
        if (change.url && (page.locationPending || change.url !== page.top.url) && website(change.url) &&
            new URL(change.url).origin === new URL(page.top.url).origin) {
            page.locationPending = true;
            page.queued = false;
            invalidate(page);
            if (pages.get(tab) === page) send(page.top,{type:"checkLocation"});
        } else if (change.status === "loading" || (change.url && change.url !== page.top.url)) retire(page);
        else if (change.status === "complete") {
            schedule(page);
        }
    });
    // Ignore delayed tab lookups when a later permission, selection, or tab event supersedes this activation.
    browser.tabs.onActivated.addListener(({tabId,windowId}) => {
        if (selectedWindowId === undefined || selectedWindowId === windowId) selectionGeneration++;
        advanceTabLifecycle(tabId);
        const selected = pages.get(tabId);
        for (const page of pages.values()) {
            if (page.windowId !== windowId) continue;
            page.active = page === selected;
            if (page !== selected && page.preview) {
                page.preview = undefined;
                schedule(page);
            }
        }
        if (selected) schedule(selected);
    });
    browser.windows?.onFocusChanged.addListener(id => {
        selectionGeneration++;
        selectedWindowId = id >= 0 ? id : undefined;
        if (id >= 0) for (const page of pages.values()) {
            if (page.windowId !== id && page.preview) {
                page.preview = undefined;
                schedule(page);
            } else if (page.active && page.windowId === id) schedule(page);
        }
    });
    browser.permissions.onRemoved.addListener(() => {
        permissionGeneration++;
        for (const page of pages.values()) {
            page.queued = false;
            page.preview = undefined;
            invalidate(page);
        }
    });
    browser.permissions.onAdded.addListener(() => {
        permissionGeneration++;
        for (const page of pages.values()) {
            page.preview = undefined;
            schedule(page);
        }
    });
}
