import { readCommittedAppearance, type Evaluate } from "./committed-appearance.ts";
import type { NativeMessagingRuntime } from "./native-messages.ts";
import type { AccessResult } from "./shared/activation.ts";
import type { ReceiverAddress } from "./shared/receiver-address.ts";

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
    runtime:NativeMessagingRuntime & {onConnect:EventSource<[Port]>};
    tabs:{
        get(id:number):Promise<Tab>;
        onActivated:EventSource<[{tabId:number}]>;
        onUpdated:EventSource<[number,{url?:string; status?:string}]>;
        onRemoved:EventSource<[number]>;
    };
    windows?:{onFocusChanged:EventSource<[number]>};
    permissions:{
        contains(query:{origins:string[]}):Promise<boolean>;
        onRemoved:EventSource<[]>;
        onAdded:EventSource<[]>;
    };
}
export type Binding = {
    recipient:ReceiverAddress; topDocument:string; navigation:number;
    generation:number; url:string; topLevelURL:string;
};
export type Wire =
    | {type:"refresh" | "invalidate" | "checkLocation"}
    | {type:"location"; observed:string}
    | {type:"start"; binding:Binding}
    | {type:"decision"; paused:false; generation:number; resolved:unknown; access:AccessResult}
    | {type:"resource"; generation:number; key:number; url:string}
    | {type:"grant"; generation:number; key:number; granted:boolean};

type Frame = {port:Port; recipient:ReceiverAddress; url:string};
type Page = {
    frames:Map<number,Frame>; top:Frame; generation:number; revision:number;
    locationPending:boolean; queued:boolean; active:boolean; navigation:number; windowId?:number;
};
export const channel = "appearance-v1";

function website(value?:string): value is string {
    if (!value) return false;
    try {
        const url = new URL(value);
        return ["https:", "http:"].includes(url.protocol) && !url.username && !url.password;
    } catch { return false; }
}

function send(frame:Frame, message:Wire) {
    try { frame.port.postMessage(message); }
    catch { frame.port.disconnect(); }
}

/** Ports identify individual documents. A frame number alone survives navigation. */
export function routeDocuments(browser:Browser, evaluate:Evaluate, access:()=>Promise<AccessResult>) {
    const pages = new Map<number,Page>();
    const epoch = crypto.randomUUID();
    let navigation = 0;
    const granted = async (address:string) => website(address) &&
        await browser.permissions.contains({origins:[`${new URL(address).origin}/*`]}) === true;

    function invalidate(page:Page) {
        page.generation++;
        for (const frame of page.frames.values()) send(frame,{type:"invalidate"});
    }
    function retire(page:Page) {
        if (pages.get(page.top.recipient.tab) !== page) return;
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
                    send(frame,{type:"decision", paused:false, generation, access:evidence, resolved:read.resolved});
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

    // Either side can observe a same-document transition first. The isolated
    // document can veto an old address, but only tabs.get supplies the new key.
    async function reconcileLocation(page:Page, observed:string) {
        const {top} = page;
        // A pending navigation already retired the last binding. Returning to
        // that same URL must supersede the lookup and establish a new binding.
        if (!page.locationPending && observed === top.url) return;
        page.locationPending = true;
        page.queued = false;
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

    browser.runtime.onConnect.addListener(port => {
        const sender = port.sender;
        const tab = sender?.tab?.id;
        const frame = sender?.frameId;
        const privateBrowsing = sender?.tab?.incognito;
        if (port.name !== channel) return;
        if (!sender || sender.id !== browser.runtime.id ||
            tab === undefined || !Number.isSafeInteger(tab) || tab < 0 ||
            frame === undefined || !Number.isSafeInteger(frame) || frame < 0 ||
            typeof privateBrowsing !== "boolean" || !website(sender.url) ||
            (sender.documentId !== undefined && (typeof sender.documentId !== "string" || !sender.documentId))) return port.disconnect();
        const connection = crypto.randomUUID();
        const item = {port, url:sender.url, recipient:{
            tab, frame, privateBrowsing, profile:epoch, connection, document:sender.documentId ?? connection,
        }};
        const prior = pages.get(tab);
        if (!frame) {
            if (prior) retire(prior);
            pages.set(tab,{top:item, frames:new Map(), generation:0, revision:-1,
                locationPending:false, queued:false, active:sender.tab?.active === true, navigation:++navigation, windowId:sender.tab?.windowId});
        }
        const page = pages.get(tab);
        if (!page || page.top.recipient.privateBrowsing !== privateBrowsing || sender.tab?.url !== page.top.url) return port.disconnect();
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
        const page = pages.get(tab);
        if (page) retire(page);
    });
    browser.tabs.onUpdated.addListener((tab,change) => {
        const page = pages.get(tab);
        if (!page) return;
        if (change.url && (page.locationPending || change.url !== page.top.url) && website(change.url) &&
            new URL(change.url).origin === new URL(page.top.url).origin) {
            page.locationPending = true;
            page.queued = false;
            invalidate(page);
            if (pages.get(tab) === page) send(page.top,{type:"checkLocation"});
        } else if (change.status === "loading" || (change.url && change.url !== page.top.url)) retire(page);
        else if (change.status === "complete") schedule(page);
    });
    browser.tabs.onActivated.addListener(({tabId}) => {
        const selected = pages.get(tabId);
        if (!selected) return;
        for (const page of pages.values()) {
            if (page.windowId === selected.windowId) page.active = page === selected;
        }
        schedule(selected);
    });
    browser.windows?.onFocusChanged.addListener(id => {
        if (id >= 0) for (const page of pages.values()) if (page.active && page.windowId === id) schedule(page);
    });
    browser.permissions.onRemoved.addListener(() => {
        for (const page of pages.values()) {
            page.queued = false;
            invalidate(page);
        }
    });
    browser.permissions.onAdded.addListener(() => {
        for (const page of pages.values()) schedule(page);
    });
}
