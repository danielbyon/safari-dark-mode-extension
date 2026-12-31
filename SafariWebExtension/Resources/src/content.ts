import { channel, type Binding, type Port, type Wire } from "./browser-authority.ts";
import { DocumentRuntime } from "./runtime.ts";
import { NativeAppearanceMonitor, type AppearanceOutputOwnership } from "./shared/native-appearance-monitor.ts";
import { deliverResolvedPreferences, DocumentReceiver } from "./shared/receiver.ts";

type Decision = Extract<Wire,{type:"decision"}>;
interface Effect {
    dispose():void;
    refresh(sheets?:Iterable<CSSStyleSheet>):unknown;
    invalidateResource(origin:string):unknown;
    withOutputSuspended<T>(sample:()=>T):T | false;
}
interface Renderer {
    createAppearanceEffect(options:Record<string,unknown>):Effect;
}

/** One isolated document owns a port. A disconnected document never borrows
 * a replacement's authority, even if the replacement has the same URL. */
export function installContent(win:Window, connect:()=>Port, renderer:Renderer, ownership:AppearanceOutputOwnership) {
    const doc = win.document;
    let port:Port | undefined;
    let binding:Binding | undefined;
    let receive:((value:Decision)=>void) | undefined;
    let receiver:DocumentReceiver | undefined;
    let pending = false;
    let sequence = 0;
    let generation = -1;
    let observed = win.location.href;
    let visible = doc.visibilityState === "visible";
    let focused = doc.hasFocus();
    const grants = new Map<number,(granted:boolean)=>void>();
    const lifetime = new (doc.defaultView?.AbortController ?? AbortController)();
    const current = () => binding && port && doc === win.document && win.location.href === binding.url ? {
        authorized:true, tab:binding.recipient.tab, frame:binding.recipient.frame,
        document:binding.recipient.document, generation:binding.generation,
        privateContext:JSON.stringify([binding.recipient.profile,binding.recipient.privateBrowsing]),
    } : undefined;

    function release() {
        for (const resolve of grants.values()) resolve(false);
        grants.clear();
    }
    const runtime = new DocumentRuntime<Decision,Decision,{dispose():void}>({
        current,
        read:(_,signal) => new Promise((resolve,reject) => {
            receive = resolve;
            signal.addEventListener("abort", () => {
                if (receive === resolve) receive = undefined;
                reject(new Error("retired"));
            }, {once:true});
        }),
        resolve:value => value,
        apply:({resolved,access,paused,editor,preview,temporaryActivation}, isCurrent) => {
            const data = binding;
            if (!data || paused !== false || !isCurrent() || access.status !== "valid") throw new Error("inactive");
            let effect:Effect | undefined;
            // Suspending the renderer itself checks authority. Re-entering the
            // appearance sampler there would recursively suspend the same effect.
            let sampling = false;
            const monitor = new NativeAppearanceMonitor(doc,{
                outputOwnership:ownership,
                withOutputSuspended:read => {
                    if (!effect) return read();
                    if (sampling) return false;
                    sampling = true;
                    try { return effect.withOutputSuspended(read); }
                    finally { sampling = false; }
                },
            });
            const authority = new DocumentReceiver(data.recipient, () => ({
                grant:isCurrent() ? "granted" : "denied", paused, access, nativeAppearance:"unknown",
                topDocument:data.topDocument, navigation:data.navigation, topLevelURL:data.topLevelURL,
                editor:isCurrent() ? editor : undefined,
            }), Date.now, (_,appearance,context) => {
                if (!context || !appearance || !isCurrent()) throw new Error("retired");
                const resourceLoader = context.createResourceLoader({granted:url => new Promise<boolean>(resolve => {
                    if (!isCurrent() || !port) return resolve(false);
                    const key = ++sequence;
                    grants.set(key,resolve);
                    port.postMessage({type:"resource", key, generation:data.generation, url});
                })});
                const active = renderer.createAppearanceEffect({
                    document:doc, appearance, url:data.url, resourceLoader,
                    isCurrent:() => isCurrent() && (sampling ? context.ownsSuspension() : context.isCurrent()),
                });
                effect = active;
                return {...active, dispose() {
                    if (effect === active) effect = undefined;
                    release();
                    active.dispose();
                }};
            }, undefined, {appearance:monitor});
            const context = {...data, systemDark:win.matchMedia("(prefers-color-scheme: dark)").matches,
                instant:new Date(), timeZone:Intl.DateTimeFormat().resolvedOptions().timeZone,
                editor, preview, temporaryActivation};
            if (!deliverResolvedPreferences(authority,context,resolved) || !isCurrent()) {
                authority.disconnect();
                throw new Error("invalid-delivery");
            }
            receiver = authority;
            return {dispose() {
                if (receiver === authority) receiver = undefined;
                authority.disconnect();
            }};
        },
    });

    function invalidate() {
        binding = undefined;
        release();
        // refresh retires the current effect before discovering the missing binding.
        void runtime.refresh();
    }
    function detach() {
        const old = port;
        port = undefined;
        invalidate();
        old?.disconnect();
    }
    function attach() {
        if (lifetime.signal.aborted || port) return;
        let client:Port;
        try { client = connect(); } catch { return; }
        port = client;
        observed = win.location.href;
        generation = -1;
        client.onDisconnect.addListener(() => {
            if (client === port) {
                port = undefined;
                invalidate();
            }
        });
        client.onMessage.addListener(message => {
            if (port !== client) return;
            if (message.type === "invalidate") return invalidate();
            if (message.type === "checkLocation") return locationChanged(true);
            if (message.type === "start") {
                if (message.binding.generation <= generation) return;
                if (message.binding.url !== win.location.href) return locationChanged(true);
                generation = message.binding.generation;
                binding = message.binding;
                void runtime.refresh();
            } else if (message.type === "decision" && message.generation === binding?.generation) {
                const deliver = receive;
                receive = undefined;
                deliver?.(message);
            } else if (message.type === "grant" && message.generation === binding?.generation) {
                grants.get(message.key)?.(message.granted === true);
                grants.delete(message.key);
            }
        });
    }

    function locationChanged(requested = false) {
        if (lifetime.signal.aborted || suspended) return;
        const address = win.location.href;
        if (!requested && observed === address) return;
        observed = address;
        if (!port || win !== win.top) {
            detach();
            attach();
            return;
        }
        invalidate();
        try { port.postMessage({type:"location", observed:address}); } catch { detach(); }
    }

    // Unseen preference changes may stay stale until a meaningful return or
    // reload. Expired access is checked locally before any asynchronous read.
    function resume() {
        if (observed !== win.location.href) return locationChanged();
        receiver?.refresh();
        if (pending) return;
        pending = true;
        queueMicrotask(() => {
            pending = false;
            if (lifetime.signal.aborted || suspended) return;
            if (!port) attach();
            else {
                try { port.postMessage({type:"refresh"}); } catch { detach(); }
            }
        });
    }
    let suspended = false;
    const options = {signal:lifetime.signal};
    win.addEventListener("pagehide", () => { suspended = true; detach(); },options);
    win.addEventListener("pageshow", event => { if (suspended || event.persisted || !port) { suspended = false; resume(); } },options);
    win.addEventListener("popstate",() => locationChanged(),options);
    win.addEventListener("hashchange",() => locationChanged(),options);
    win.addEventListener("blur", () => { focused = false; },options);
    win.addEventListener("focus", () => {
        if (!focused && doc.hasFocus()) { focused = true; resume(); }
    },options);
    doc.addEventListener("visibilitychange", () => {
        const next = doc.visibilityState === "visible";
        if (next && !visible) resume();
        visible = next;
    },options);
    win.matchMedia("(prefers-color-scheme: dark)").addEventListener("change",resume,options);
    attach();
    return () => { lifetime.abort(); detach(); runtime.disconnect(); };
}

const host = globalThis as typeof globalThis & {
    browser?:{runtime:{connect(options:{name:string}):Port}};
    WebsiteRenderer?:Renderer;
    DarkReader?:{outputOwnership:AppearanceOutputOwnership};
};
const api = host.browser?.runtime;
if (api && host.WebsiteRenderer && host.DarkReader?.outputOwnership) {
    installContent(window, () => api.connect({name:channel}), host.WebsiteRenderer, host.DarkReader.outputOwnership);
}
