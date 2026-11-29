import { fixtureOrigins } from "./fixture-config.ts";
import { captureNativeDark, type NativeAppearance } from "./native-dark.ts";
import { createReceiverBinding, receiverToken } from "./receiver-binding.ts";

type Port = browser.runtime.Port;
type Fields = Record<string, string | number | boolean | null>;
type Sample = {event: string; ms: number; fields: Fields};
type Grant = {port: Port; revision: number; inputRevision: number; generation: number};
type Decision = {type: string; revision: number; inputRevision: number; enabled: boolean; renderer: string};
type Owner = {doc: Document; grant: Grant} & ({sheet: CSSStyleSheet} | {node: HTMLStyleElement});
const foreground = "rgb(224, 244, 255)";
const background = "rgb(24, 26, 27)";
const rule = `:root { color: ${foreground} !important; background-color: ${background} !important; }`;

// Match the document routes accepted by the probe background, including the calibration tab.
const fixturePages = new Set(["/", "/page.html", "/next/page.html", "/private/page.html", "/frame.html"]);
function fixture() {
    const page = new URL(location.href);
    return !page.username && !page.password && fixturePages.has(page.pathname) &&
        [fixtureOrigins.top, fixtureOrigins.frame, fixtureOrigins.denied].includes(page.origin);
}

function colors(doc: Document) {
    const css = doc.defaultView?.getComputedStyle(doc.documentElement);
    const color = (value?: string) => value && /^rgba?\([0-9., %/]+\)$/.test(value) ? value : null;
    return {foreground: color(css?.color), background: color(css?.backgroundColor)};
}

function occurrences(handle: Owner) {
    if ("node" in handle) return Number(handle.node.ownerDocument === handle.doc && handle.node.isConnected);
    return (handle.doc.adoptedStyleSheets ?? []).filter(sheet => sheet === handle.sheet).length;
}

function removeOwned(handle: Owner) {
    if ("node" in handle) {
        if (handle.node.ownerDocument === handle.doc) handle.node.remove();
    } else {
        const current = handle.doc.adoptedStyleSheets ?? [];
        if (current.includes(handle.sheet)) handle.doc.adoptedStyleSheets = current.filter(sheet => sheet !== handle.sheet);
    }
}

function errorClass(error: unknown) {
    const name = error && typeof error === "object" && "name" in error && typeof error.name === "string" ? error.name : "";
    return ["TypeError", "SyntaxError", "SecurityError", "NotAllowedError", "NotSupportedError"].includes(name) ? name : "Other";
}

function start(doc: Document) {
    const registration = receiverToken();
    const media = matchMedia("(prefers-color-scheme: dark)");
    const samples: Sample[] = [];
    let port: Port | undefined;
    let binding: ReturnType<typeof createReceiverBinding> | undefined;
    let url = location.href;
    let parked = false;
    let generation = 0;
    let inputRevision = 0;
    let reportedRevision = 0;
    let native: NativeAppearance | undefined;
    let systemDark: boolean | undefined;
    let ready = doc.readyState !== "loading";
    let wanted: Grant | undefined;
    let owner: Owner | undefined;
    let retired: Owner | undefined;
    let writing = false;

    (globalThis as typeof globalThis & {safariProbeObservations?: () => Sample[]}).safariProbeObservations =
        () => samples.map(row => ({...row, fields: {...row.fields}}));

    function post(message: object) {
        binding?.send(message);
    }
    function recordLocal(event: string, fields: Fields) {
        const ms = Math.round(performance.now());
        samples.push({event, ms, fields});
        if (samples.length > 256) samples.shift();
        return ms;
    }
    function trace(event: string, fields: Fields = {}) {
        const ms = recordLocal(event, fields);
        post({type: "trace", event, fields: {ms, ...fields}});
    }

    function dropPort(close = true) {
        const previous = port;
        binding?.close();
        binding = undefined;
        port = undefined;
        retired = undefined;
        wanted = undefined;
        observer.disconnect();
        reconcile();
        if (close) {
            try { previous?.disconnect(); } catch { /* The failed send may have already closed this port. */ }
        }
    }

    function refresh(force = false) {
        if (parked || document !== doc) {
            if (port || owner) dropPort();
            return false;
        }
        if (url !== location.href) {
            url = location.href;
            dropPort();
            connect();
            return false;
        }
        if (!binding?.ready || !port || !ready) return false;
        const pending = [...doc.querySelectorAll<HTMLLinkElement>('link[rel~="stylesheet"]')].some(link => !link.disabled && !link.sheet);
        if (!native && pending && doc.readyState !== "complete") return false;
        const sheets = [...doc.styleSheets, ...(doc.adoptedStyleSheets ?? [])].filter(sheet =>
            !owner || ("sheet" in owner ? sheet !== owner.sheet : sheet.ownerNode !== owner.node && sheet !== owner.node.sheet));
        const result = captureNativeDark(sheets, query => matchMedia(query).matches, pending)();
        const changed = native?.scheme !== result.scheme || native.reason !== result.reason || systemDark !== media.matches;
        if (changed || force) {
            native = result;
            systemDark = media.matches;
            if (changed) {
                inputRevision++;
                wanted = undefined;
            }
            const revision = inputRevision;
            const current = port;
            reconcile();
            if (port === current && inputRevision === revision) {
                trace("native-dark-read", {...result});
                if (current && port === current && inputRevision === revision) {
                    reportedRevision = revision;
                    post({type: "report", nativeDark: result.scheme, systemDark, inputRevision});
                }
            }
        }
        return true;
    }

    function current(grant: Grant) {
        return refresh() && wanted === grant && port === grant.port && inputRevision === grant.inputRevision;
    }

    function install(grant: Grant) {
        const fields = {revision: grant.revision, generation: grant.generation};
        const values = new URL(url).searchParams.getAll("marker");
        const inline = values.length === 1 && values[0] === "inline";
        let stage = "construct";
        try {
            const before = colors(doc);
            if (!current(grant)) return;
            const handle: Owner = inline ? {doc, grant, node: doc.createElement("style")} : {doc, grant, sheet: new CSSStyleSheet()};
            owner = handle;
            trace("marker-stage", {...fields, mode: inline ? "inline" : "constructed", stage, result: "created"});
            if (!current(grant)) return;
            stage = "replace";
            if ("sheet" in handle) handle.sheet.replaceSync(rule);
            else handle.node.textContent = rule;
            trace("marker-stage", {...fields, stage, result: "prepared"});
            stage = "attach";
            if (!current(grant)) return;
            if ("sheet" in handle) handle.doc.adoptedStyleSheets.push(handle.sheet);
            else (doc.head ?? doc.documentElement).append(handle.node);
            if (!current(grant)) return;
            trace("marker-inserted", {...fields, occurrences: occurrences(handle)});
            if (!current(grant)) return;
            const after = colors(doc);
            const changed = before.foreground !== after.foreground || before.background !== after.background;
            const matched = after.foreground === foreground && after.background === background;
            const result = !before.foreground || !before.background || !after.foreground || !after.background ? "unavailable"
                : matched ? (changed ? "applied" : "already-matched") : (changed ? "mismatch" : "unchanged");
            trace("marker-root-style", {...fields, result, beforeColor: before.foreground, beforeBackground: before.background,
                expectedColor: foreground, expectedBackground: background, afterColor: after.foreground, afterBackground: after.background});
        } catch (error) {
            if (wanted === grant) wanted = undefined;
            trace("render-error", {...fields, stage, errorClass: errorClass(error)});
        }
    }

    function removeAndMeasure(handle: Owner, pass: number) {
        const fields = {revision: handle.grant.revision, generation: handle.grant.generation, pass};
        try {
            const before = occurrences(handle);
            removeOwned(handle);
            const remaining = occurrences(handle);
            trace("marker-removal", {...fields, before, remaining});
            return remaining === 0;
        } catch (error) {
            trace("teardown-error", {...fields, errorClass: errorClass(error)});
            return false;
        }
    }

    // The button's page listener records the first removal before the click bubbles here.
    // A second click lets the page sample the list after the same handle was removed twice.
    doc.addEventListener("click", event => {
        const handle = retired;
        if (!handle || !event.isTrusted || event.target !== doc.getElementById("sample") ||
            document !== doc || location.href !== url || port !== handle.grant.port || parked || wanted) return;
        retired = undefined;
        removeAndMeasure(handle, 2);
    });

    function reconcile() {
        if (writing) return;
        writing = true;
        try {
            // A synchronous callback can supersede the decision during a trace or DOM write.
            // Finish with the newest decision and clean up each superseded handle in its own document.
            while (owner?.grant !== wanted) {
                if (owner) {
                    const handle = owner;
                    if (!removeAndMeasure(handle, 1)) return;
                    const page = new URL(url);
                    if (document === doc && port === handle.grant.port && !parked && !wanted &&
                        page.pathname === "/page.html" && page.searchParams.get("inventory") === "1") retired = handle;
                    owner = undefined;
                } else if (wanted) install(wanted);
            }
        } finally { writing = false; }
    }

    function connect() {
        if (port || parked || document !== doc || !fixture()) return;
        url = location.href;
        const connection = receiverToken();
        let active: Port;
        try { active = browser.runtime.connect({name: `probe-document:${connection}`}); }
        catch { trace("document-port-unavailable"); return; }
        port = active;
        reportedRevision = 0;
        let last = -1;
        const receiver = createReceiverBinding(registration, connection, {
            register: request => browser.runtime.sendMessage(request),
            post: message => active.postMessage(message),
            onFailure() { if (port === active) dropPort(); },
            onReady() {
                if (port !== active) return;
                trace("injected", {readyState: doc.readyState, top: window === window.top});
                if (port !== active) return;
                if (location.href !== url || doc !== document || parked) {
                    refresh();
                    return;
                }
                observer.observe(doc, {subtree: true, childList: true, characterData: true, attributes: true});
                refresh(true);
            },
            onForeign(message) {
                const type = message.type === "decision" || message.type === "read-result" ? message.type : "other";
                const fields: Fields = {type};
                if (typeof message.revision === "number" && Number.isSafeInteger(message.revision)) fields.revision = message.revision;
                recordLocal("foreign-delivery-rejected", fields);
            },
        });
        binding = receiver;
        active.onMessage.addListener(raw => {
            if (port !== active || !receiver.accept(raw)) return;
            const message = raw as Decision;
            if (message.type !== "decision" ||
                typeof message.enabled !== "boolean" ||
                !Number.isSafeInteger(message.revision) || message.revision <= last) return;
            if (message.enabled && (!refresh() || !reportedRevision || message.inputRevision !== inputRevision || reportedRevision !== inputRevision)) return;
            if (port !== active || message.revision <= last) return;
            last = message.revision;
            if (message.enabled && message.renderer === "marker") {
                // Fixed Graphite CSS is identical across eligible decisions. Reattaching a
                // settled sheet would change the site's order and its reference sample.
                if (writing || !owner || owner.grant !== wanted || !occurrences(owner)) {
                    wanted = {port: active, revision: last, inputRevision, generation: ++generation};
                }
                retired = undefined;
            } else wanted = undefined;
            trace("content-decision", {revision: last, enabled: message.enabled, generation});
            reconcile();
        });
        active.onDisconnect.addListener(() => {
            if (port !== active) return;
            dropPort(false);
            trace("document-disconnected");
        });
    }

    const observer = new MutationObserver(() => refresh());
    doc.addEventListener("DOMContentLoaded", () => { ready = true; refresh(); }, {once: true});
    window.addEventListener("load", () => refresh());
    media.addListener(() => refresh());
    for (const event of ["hashchange", "popstate"]) window.addEventListener(event, () => refresh());
    window.addEventListener("pagehide", () => { parked = true; dropPort(); });
    window.addEventListener("pageshow", () => {
        parked = false;
        connect();
    });
    window.addEventListener("focus", connect);
    window.addEventListener("pointerdown", connect, {capture: true});
    doc.addEventListener("visibilitychange", () => { if (!doc.hidden) { connect(); refresh(); } });
    setInterval(() => { if (refresh()) reconcile(); }, 500);
    connect();
}

if (fixture()) start(document);
