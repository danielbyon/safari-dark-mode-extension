import type { NativeAppearance } from "./activation.ts";
import { isStylesheetAttached, observeCSSOM, resolveOpenShadowRoot, resolveStylesheetAddress } from "./cssom-notifications.ts";

type RGB = { red: number; green: number; blue: number; alpha: number };

function parseColor(value: string | undefined): RGB | undefined {
    if (!value || value.trim().toLowerCase() === "transparent") return undefined;
    const match = /^(rgb|rgba)\((.*)\)$/i.exec(value.trim());
    if (!match) return undefined;
    const [channels, alphaText] = match[2].split("/");
    const parts = channels.includes(",")
        ? channels.split(",").map((part) => part.trim())
        : channels.trim().split(/\s+/);
    let alphaPart = alphaText?.trim();
    if (alphaPart === undefined && parts.length === 4) {
        if (match[1].toLowerCase() !== "rgba") return undefined;
        const legacyAlpha = parts.pop();
        if (legacyAlpha === undefined) return undefined;
        alphaPart = legacyAlpha;
    }
    if (parts.length !== 3) return undefined;
    const channel = (part: string): number | undefined => {
        const percent = part.endsWith("%");
        const number = Number.parseFloat(percent ? part.slice(0, -1) : part);
        if (!Number.isFinite(number)) return undefined;
        return Math.max(0, Math.min(255, percent ? number * 2.55 : number));
    };
    const red = channel(parts[0]);
    const green = channel(parts[1]);
    const blue = channel(parts[2]);
    const alpha = alphaPart === undefined ? 1 : Number.parseFloat(alphaPart);
    if (red === undefined || green === undefined || blue === undefined || !Number.isFinite(alpha)) return undefined;
    return { red, green, blue, alpha: Math.max(0, Math.min(1, alpha)) };
}

function composite(foreground: RGB, background: RGB): RGB {
    const alpha = foreground.alpha + background.alpha * (1 - foreground.alpha);
    if (alpha === 0) return { red: 0, green: 0, blue: 0, alpha: 0 };
    const channel = (front: number, back: number) =>
        (front * foreground.alpha + back * background.alpha * (1 - foreground.alpha)) / alpha;
    return {
        red: channel(foreground.red, background.red),
        green: channel(foreground.green, background.green),
        blue: channel(foreground.blue, background.blue),
        alpha,
    };
}

function effectiveCanvasColor(document: Document, computed: Map<Element, CSSStyleDeclaration>): RGB | undefined {
    const root = document.documentElement;
    const body = document.body;
    const rootColor = root ? parseColor(computed.get(root)?.backgroundColor) : undefined;
    const bodyColor = body ? parseColor(computed.get(body)?.backgroundColor) : undefined;
    // An opaque root background is the page canvas; body colors remain page content.
    if (rootColor && rootColor.alpha >= 0.98) return rootColor;
    if (!bodyColor || bodyColor.alpha >= 0.98) return bodyColor ?? rootColor;
    if (!rootColor) return undefined;
    return composite(bodyColor, rootColor);
}

function schemeSignal(value: string | undefined): NativeAppearance | undefined {
    const schemes = new Set((value?.toLowerCase().match(/\b(?:light|dark)\b/g) ?? []));
    if (schemes.size !== 1) return undefined;
    return schemes.values().next().value as NativeAppearance;
}

function canvasSignal(color: RGB | undefined): NativeAppearance | undefined {
    if (!color || color.alpha < 0.98) return undefined;
    const linear = [color.red, color.green, color.blue].map((component) => {
        const normalized = component / 255;
        return normalized <= 0.04045 ? normalized / 12.92 : ((normalized + 0.055) / 1.055) ** 2.4;
    });
    const luminance = 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2];
    if (luminance <= 0.25) return "dark";
    if (luminance >= 0.78) return "light";
    return undefined;
}

/** Classifies a page from its color-scheme declarations and document canvas colors. */
export function classifyNativeAppearance(document: Document): NativeAppearance {
    try {
        const computed = new Map<Element, CSSStyleDeclaration>();
        const view = document.defaultView;
        const declarations: NativeAppearance[] = [];
        for (const element of [document.documentElement, document.body]) {
            if (!element) continue;
            const style = view?.getComputedStyle(element);
            if (!style) continue;
            computed.set(element, style);
            const signal = schemeSignal(style.colorScheme);
            if (signal) declarations.push(signal);
        }
        for (const meta of document.querySelectorAll('meta[name="color-scheme"]')) {
            const signal = schemeSignal(meta.getAttribute("content") ?? undefined);
            if (signal) declarations.push(signal);
        }
        const canvas = canvasSignal(effectiveCanvasColor(document, computed));
        if (canvas) declarations.push(canvas);
        if (declarations.length === 0 || new Set(declarations).size !== 1) return "unknown";
        return declarations[0];
    } catch {
        return "unknown";
    }
}

/** Exposes Foundation F's existing renderer ownership checks to page observation. */
export interface AppearanceOutputOwnership {
    isOwnedNode(node: Node): boolean;
    ownsAttribute?(element: Element, name: string): boolean;
    ownsStyleProperty?(element: Element, name: string): boolean;
}

/** Supplies renderer ownership and output-suspension hooks for one authorized document. */
export interface NativeAppearanceEnvironment {
    outputOwnership: AppearanceOutputOwnership;
    withOutputSuspended<T>(readWebsite: () => T): T | false;
}

/** Provides a page appearance sample and bounded invalidation hooks to a receiver. */
export interface NativeAppearanceSource {
    current(): NativeAppearance;
    observe(notify: (change?: AppearanceChange) => void, signal: AbortSignal): () => void;
}

export type AppearanceChange =
    | { kind: "stylesheets"; sheets: readonly CSSStyleSheet[] }
    | { kind: "all-stylesheets" };

function isRendererOwnedNode(node: Node, ownership: AppearanceOutputOwnership): boolean {
    let current: Node | null = node;
    while (current) {
        try {
            if (ownership.isOwnedNode(current) === true) return true;
        } catch {
            return false;
        }
        current = current.parentNode;
    }
    return false;
}

function websiteMutation(record: MutationRecord, ownership: AppearanceOutputOwnership): boolean {
    if (record.type === "attributes" && record.target.nodeType === 1) {
        const element = record.target as Element;
        try {
            if (ownership.ownsAttribute?.(element, record.attributeName ?? "") === true) return false;
        } catch {
            // A failed ownership query leaves the change eligible for reevaluation.
        }
        return !isRendererOwnedNode(element, ownership);
    }
    if (record.type === "childList") {
        const changed = [...record.addedNodes, ...record.removedNodes];
        if (record.target?.nodeType === 1 && (record.target as Element).localName === "style" &&
            isRendererOwnedNode(record.target, ownership) && changed.length > 0 &&
            changed.every((node) => node.nodeType === 3)) return false;
        return changed.some((node) => !isRendererOwnedNode(node, ownership));
    }
    return !isRendererOwnedNode(record.target as Node, ownership);
}

function observeDocument(
    document: Document,
    notify: (change?: AppearanceChange) => void,
    signal: AbortSignal,
    ownership: AppearanceOutputOwnership,
    isRendererOwnedSheet: (sheet: CSSStyleSheet) => boolean,
    setSample: (sample: <T>(read: (completed: () => void) => T) => T) => void,
): () => void {
    if (signal.aborted) return () => {};
    let stopped = false;
    let refreshQueued = false;
    let refreshAllStylesheets = false;
    const changedStylesheets = new Set<CSSStyleSheet>();
    const cleanup: Array<() => void> = [];
    const observers: MutationObserver[] = [];
    const requestRefresh = (change?: AppearanceChange) => {
        if (signal.aborted || stopped) return;
        if (change?.kind === "all-stylesheets") {
            refreshAllStylesheets = true;
            changedStylesheets.clear();
        } else if (change?.kind === "stylesheets" && !refreshAllStylesheets) {
            for (const sheet of change.sheets) changedStylesheets.add(sheet);
        }
        if (refreshQueued) return;
        refreshQueued = true;
        queueMicrotask(() => {
            refreshQueued = false;
            if (signal.aborted || stopped) return;
            const changed = refreshAllStylesheets
                ? { kind: "all-stylesheets" } as const
                : changedStylesheets.size > 0
                    ? { kind: "stylesheets", sheets: [...changedStylesheets] } as const
                    : undefined;
            refreshAllStylesheets = false;
            changedStylesheets.clear();
            try {
                notify(changed);
            } catch {
                // Page notifications request reevaluation and carry no authority.
            }
        });
    };
    const view = document.defaultView;
    const Observer = view?.MutationObserver;
    const observeRoot = (root: Node) => {
        if (!Observer) return;
        try {
            const observer = new Observer((records) => processMutationRecords(records));
            observers.push(observer);
            observer.observe(root, {
                attributes: true,
                attributeOldValue: true,
                attributeFilter: ["class", "content", "data-theme", "disabled", "href", "media", "rel", "style", "title", "type"],
                characterData: true,
                childList: true,
                subtree: true,
            });
            cleanup.push(() => observer.disconnect());
        } catch {
            // CSSOM and media-query signals remain available if DOM observation is unsupported.
        }
    };
    const processMutationRecords = (
        records: MutationRecord[],
        suppressedStyleTargets = new Set<Element>(),
    ) => {
                let websiteChanged = false;
                let stylesheetChanged = false;
                for (let index = 0; index < records.length; index++) {
                    const record = records[index];
                    if (record.type === "attributes" && record.attributeName === "style" &&
                        suppressedStyleTargets.has(record.target as Element)) continue;
                    if (!websiteMutation(record, ownership)) continue;
                    websiteChanged = true;
                    if (record.type === "attributes" && record.target.nodeType === 1) {
                        const element = record.target as Element;
                        if (element.localName === "style" || element.localName === "link") stylesheetChanged = true;
                    } else if (record.type === "childList") {
                        const changed = [...record.addedNodes, ...record.removedNodes];
                        if (changed.some((node) => node.nodeType === 1 &&
                            ((node as Element).localName === "style" || (node as Element).localName === "link" ||
                                (node as Element).querySelector?.("style,link[rel~='stylesheet']")))) {
                            stylesheetChanged = true;
                        }
                    } else if (record.type === "characterData" &&
                        (record.target as CharacterData).parentElement?.localName === "style") {
                        stylesheetChanged = true;
                    }
                }
                if (records.some((record) => record.type === "childList")) observeOpenRoots(document);
                if (stylesheetChanged) requestRefresh({ kind: "all-stylesheets" });
                else if (websiteChanged) requestRefresh();
    };
    setSample(<T>(read: (completed: () => void) => T): T => {
        for (const observer of observers) processMutationRecords(observer.takeRecords());
        let result: T;
        let readCompleted = false;
        try {
            result = read(() => { readCompleted = true; });
        } catch (error) {
            for (const observer of observers) processMutationRecords(observer.takeRecords());
            throw error;
        }
        const pending = observers.map((observer) => observer.takeRecords());
        const suppressed = new Set<Element>();
        if (readCompleted && result !== false) for (const records of pending) {
            const firstStyle = new Map<Element, string | null>();
            for (const record of records) {
                if (record.type === "attributes" && record.attributeName === "style" && record.target.nodeType === 1) {
                    const element = record.target as Element;
                    if (!firstStyle.has(element)) firstStyle.set(element, record.oldValue);
                }
            }
            for (const [element, before] of firstStyle) {
                if (element.getAttribute("style") === before) suppressed.add(element);
            }
        }
        pending.forEach((records) => {
            processMutationRecords(records, readCompleted && result !== false ? suppressed : new Set<Element>());
        });
        return result;
    });

    const observedRoots = new WeakSet<ShadowRoot>();
    const observeOpenRoots = (root: ParentNode) => {
        if (!document.defaultView) return;
        for (const host of root.querySelectorAll?.("*") ?? []) {
            const shadow = (host as Element).shadowRoot;
            if (shadow?.mode !== "open" || observedRoots.has(shadow)) continue;
            observedRoots.add(shadow);
            observeRoot(shadow);
            observeOpenRoots(shadow);
        }
    };
    if (document.documentElement) {
        observeRoot(document.documentElement);
        observeOpenRoots(document);
    }
    cleanup.push(
        observeCSSOM(
            document,
            (sheet) => requestRefresh(sheet ? { kind: "stylesheets", sheets: [sheet] } : { kind: "all-stylesheets" }),
            (node) => isRendererOwnedNode(node, ownership),
            isRendererOwnedSheet,
        ),
    );

    const media = view?.matchMedia?.("(prefers-color-scheme: dark)");
    if (media?.addEventListener) {
        const onMediaChange = () => requestRefresh();
        media.addEventListener("change", onMediaChange);
        cleanup.push(() => media.removeEventListener("change", onMediaChange));
    } else if (media?.addListener) {
        const onMediaChange = () => requestRefresh();
        media.addListener(onMediaChange);
        cleanup.push(() => media.removeListener(onMediaChange));
    }

    const onPageLoad = (event: Event) => {
        const target = event.target as Node | null;
        if (target?.nodeType !== 1) return;
        const element = target as HTMLLinkElement;
        if (element.localName.toLowerCase() !== "link" || !element.relList.contains("stylesheet")) return;
        requestRefresh({ kind: "all-stylesheets" });
    };
    const onPageNotice = (event: Event) => {
        if (event.type === "website-renderer-inline-style-change") {
            requestRefresh();
            return;
        }
        try {
            const detail = (event as CustomEvent<{ sheet?: CSSStyleSheet; address?: unknown }>).detail;
            const suppliedSheet = detail?.sheet;
            const sheet = suppliedSheet && isStylesheetAttached(document, suppliedSheet)
                ? suppliedSheet
                : resolveStylesheetAddress(document, detail?.address);
            if (sheet) {
                const owner = sheet.ownerNode;
                if (isRendererOwnedSheet(sheet) || (owner && isRendererOwnedNode(owner, ownership))) return;
                requestRefresh({ kind: "stylesheets", sheets: [sheet] });
                return;
            }
            if (suppliedSheet || detail?.address) return;
            requestRefresh({ kind: "all-stylesheets" });
        } catch {
            // A malformed page event cannot authorize work or interrupt observation.
        }
    };
    const onOpenShadowRoot = (event: Event) => {
        try {
            const detail = (event as CustomEvent<{ address?: unknown }>).detail;
            const root = resolveOpenShadowRoot(document, detail?.address);
            if (root?.mode !== "open" || root.host?.ownerDocument !== document || root.host.shadowRoot !== root ||
                observedRoots.has(root)) return;
            observedRoots.add(root);
            observeRoot(root);
            observeOpenRoots(root);
            requestRefresh({ kind: "all-stylesheets" });
        } catch {
            // A malformed page event cannot add a root to the receiver's observation scope.
        }
    };
    document.addEventListener("load", onPageLoad, true);
    document.addEventListener("website-renderer-inline-style-change", onPageNotice, true);
    document.addEventListener("website-renderer-stylesheet-replaced", onPageNotice);
    document.addEventListener("website-renderer-cssom-change", onPageNotice);
    document.addEventListener("website-renderer-open-shadow-root", onOpenShadowRoot);
    cleanup.push(() => {
        document.removeEventListener("load", onPageLoad, true);
        document.removeEventListener("website-renderer-inline-style-change", onPageNotice, true);
        document.removeEventListener("website-renderer-stylesheet-replaced", onPageNotice);
        document.removeEventListener("website-renderer-cssom-change", onPageNotice);
        document.removeEventListener("website-renderer-open-shadow-root", onOpenShadowRoot);
    });

    const stop = () => {
        if (stopped) return;
        stopped = true;
        signal.removeEventListener("abort", stop);
        for (const release of cleanup.reverse()) release();
    };
    signal.addEventListener("abort", stop, { once: true });
    if (signal.aborted) stop();
    return stop;
}

/** Classifies and observes one document while its receiver work remains authorized. */
export class NativeAppearanceMonitor implements NativeAppearanceSource {
    readonly #document: Document;
    readonly #environment: NativeAppearanceEnvironment;
    readonly #rendererOwnedSheets = new WeakSet<CSSStyleSheet>();
    #sample: <T>(read: (completed: () => void) => T) => T = (read) => read(() => {});

    constructor(document: Document, environment: NativeAppearanceEnvironment) {
        this.#document = document;
        this.#environment = environment;
    }

    #rememberRendererSheets(visible: Set<CSSStyleSheet>, website: Set<CSSStyleSheet> | undefined): void {
        if (!website) return;
        for (const sheet of visible) {
            if (!website.has(sheet)) this.#rendererOwnedSheets.add(sheet);
        }
    }

    current(): NativeAppearance {
        try {
            const visibleSheets = new Set(this.#document.adoptedStyleSheets ?? []);
            let websiteSheets: Set<CSSStyleSheet> | undefined;
            const result = this.#sample((completed) => this.#environment.withOutputSuspended(() => {
                websiteSheets = new Set(this.#document.adoptedStyleSheets ?? []);
                const classified = classifyNativeAppearance(this.#document);
                completed();
                return classified;
            }));
            this.#rememberRendererSheets(visibleSheets, websiteSheets);
            return result === false ? "unknown" : result;
        } catch {
            return "unknown";
        }
    }

    observe(notify: (change?: AppearanceChange) => void, signal: AbortSignal): () => void {
        return observeDocument(
        this.#document,
            notify,
            signal,
            this.#environment.outputOwnership,
            (sheet) => this.#rendererOwnedSheets.has(sheet),
            (sample) => { this.#sample = sample; },
        );
    }
}
