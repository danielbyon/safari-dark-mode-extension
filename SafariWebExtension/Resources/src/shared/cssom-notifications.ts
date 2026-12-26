interface Subscription {
    document: Document;
    notify: (sheet?: CSSStyleSheet) => void;
    isRendererOwnedNode?: (node: Node) => boolean;
    isRendererOwnedSheet?: (sheet: CSSStyleSheet) => boolean;
    adoptedLists: Set<object>;
    adoptedListReferenceCounts: Map<object, number>;
    adoptedListByOwner: WeakMap<object, object>;
    rendererWriteDepth: number;
    active: boolean;
}

interface PatchState {
    subscriptions: Set<Subscription>;
    restore: Array<() => void>;
    adoptedLists: WeakMap<object, Set<Subscription>>;
    adoptedOwners: WeakSet<object>;
}

const patchStates = new WeakMap<object, PatchState>();

function stylesheetFor(target: unknown): CSSStyleSheet | undefined {
    if (target === null || typeof target !== "object") return undefined;
    const value = target as {
        parentStyleSheet?: CSSStyleSheet | null;
        parentRule?: CSSRule | null;
    };
    return value.parentStyleSheet ?? value.parentRule?.parentStyleSheet ?? (target as CSSStyleSheet);
}

export function isStylesheetAttached(document: Document, sheet: CSSStyleSheet): boolean {
    const visited = new Set<ShadowRoot>();
    const belongsToRoot = (root: Document | ShadowRoot): boolean => {
        if (Array.from(root.adoptedStyleSheets ?? []).includes(sheet)) return true;
        if (root === document && Array.from(document.styleSheets).includes(sheet)) return true;
        for (const node of root.querySelectorAll?.("style,link") ?? []) {
            if ((node as HTMLStyleElement | HTMLLinkElement).sheet === sheet) return true;
        }
        for (const host of root.querySelectorAll?.("*") ?? []) {
            const shadow = (host as Element).shadowRoot;
            if (shadow?.mode !== "open" || visited.has(shadow)) continue;
            visited.add(shadow);
            if (belongsToRoot(shadow)) return true;
        }
        return false;
    };
    return belongsToRoot(document);
}

export interface StylesheetAddress {
    root: "document" | "shadow";
    hostPath?: readonly number[];
    rootPath?: readonly (readonly number[])[];
    ownerPath?: readonly number[];
    adoptedIndex?: number;
}

function nodeAtPath(root: Node, path: unknown): Node | undefined {
    if (!Array.isArray(path) || path.length > 256) return undefined;
    let current: Node = root;
    for (const index of path) {
        if (!Number.isSafeInteger(index) || index < 0 || index >= current.childNodes.length) return undefined;
        const child = current.childNodes[index];
        if (!child) return undefined;
        current = child;
    }
    return current;
}

/** Resolves a primitive open-shadow-root address against the receiver's live document. */
export function resolveOpenShadowRoot(document: Document, value: unknown): ShadowRoot | undefined {
    try {
        if (!value || typeof value !== "object") return undefined;
        const address = value as Partial<StylesheetAddress>;
        if (address.root !== "shadow") return undefined;
        if (Array.isArray(address.rootPath)) {
            if (address.rootPath.length === 0 || address.rootPath.length > 256) return undefined;
            let currentRoot: Document | ShadowRoot = document;
            let resolvedRoot: ShadowRoot | undefined;
            for (const hostPath of address.rootPath) {
                const host = nodeAtPath(currentRoot, hostPath);
                if (host?.nodeType !== 1 || (host as Element).ownerDocument !== document) return undefined;
                const shadow = (host as Element).shadowRoot;
                if (shadow?.mode !== "open" || shadow.host !== host) return undefined;
                currentRoot = shadow;
                resolvedRoot = shadow;
            }
            return resolvedRoot;
        }
        const host = nodeAtPath(document, address.hostPath);
        if (host?.nodeType !== 1 || (host as Element).ownerDocument !== document) return undefined;
        const shadow = (host as Element).shadowRoot;
        if (shadow?.mode !== "open" || shadow.host !== host) return undefined;
        return shadow;
    } catch {
        return undefined;
    }
}

/** Resolves a primitive MAIN-world sheet address against the receiver's live document. */
export function resolveStylesheetAddress(document: Document, value: unknown): CSSStyleSheet | undefined {
    try {
        if (!value || typeof value !== "object") return undefined;
        const address = value as Partial<StylesheetAddress>;
        let root: Document | ShadowRoot;
        if (address.root === "document") {
            root = document;
        } else if (address.root === "shadow") {
            const shadow = resolveOpenShadowRoot(document, address);
            if (!shadow) return undefined;
            root = shadow;
        } else {
            return undefined;
        }

        let sheet: CSSStyleSheet | undefined;
        if (address.ownerPath !== undefined) {
            const owner = nodeAtPath(root, address.ownerPath);
            if (owner?.nodeType !== 1) return undefined;
            const element = owner as HTMLStyleElement | HTMLLinkElement;
            if (element.localName !== "style" && element.localName !== "link") return undefined;
            sheet = element.sheet ?? undefined;
        } else if (Number.isSafeInteger(address.adoptedIndex) && (address.adoptedIndex as number) >= 0) {
            sheet = Array.from(root.adoptedStyleSheets ?? [])[address.adoptedIndex as number];
        }
        return sheet && isStylesheetAttached(document, sheet) ? sheet : undefined;
    } catch {
        return undefined;
    }
}

function notifyForTarget(
    state: PatchState,
    target: unknown,
    eligibleSubscriptions: Iterable<Subscription> = state.subscriptions,
): void {
    const sheet = stylesheetFor(target);
    if (!sheet) return;
    for (const subscription of eligibleSubscriptions) {
        try {
            if (!state.subscriptions.has(subscription)) continue;
            if (subscription.rendererWriteDepth > 0) continue;
            if (!isStylesheetAttached(subscription.document, sheet)) continue;
            const owner = sheet.ownerNode;
            if (owner && subscription.isRendererOwnedNode?.(owner) === true) continue;
            if (subscription.isRendererOwnedSheet?.(sheet) === true) continue;
            subscription.notify(sheet);
        } catch {
            // A notification cannot change the result of the page's CSSOM operation.
        }
    }
}

function patchMethod(
    state: PatchState,
    prototype: object | undefined,
    name: string,
): (() => void) | undefined {
    if (!prototype) return undefined;
    const descriptor = Object.getOwnPropertyDescriptor(prototype, name);
    if (!descriptor || typeof descriptor.value !== "function") return undefined;
    const original = descriptor.value as (...args: unknown[]) => unknown;
    const wrapped = function (this: unknown, ...args: unknown[]): unknown {
        const eligibleSubscriptions = name === "replace" ? new Set(state.subscriptions) : undefined;
        const result = Reflect.apply(original, this, args);
        if (name === "replace" && result !== null && typeof result === "object" &&
            typeof (result as { then?: unknown }).then === "function") {
            return Promise.resolve(result).then(
                (value) => {
                    try {
                        notifyForTarget(state, this, eligibleSubscriptions);
                    } catch {
                        // A refresh failure cannot change a successful stylesheet replacement.
                    }
                    return value;
                },
                (reason: unknown) => {
                    throw reason;
                },
            );
        } else {
            notifyForTarget(state, this);
        }
        return result;
    };
    try {
        Object.defineProperty(prototype, name, { ...descriptor, value: wrapped });
    } catch {
        return undefined;
    }
    return () => {
        try {
            if (Reflect.get(prototype, name) === wrapped) Object.defineProperty(prototype, name, descriptor);
        } catch {
            // Leave a page replacement intact if it changed the method after observation began.
        }
    };
}

function patchSetter(state: PatchState, prototype: object | undefined, name: string): (() => void) | undefined {
    if (!prototype) return undefined;
    let owner: object | null = prototype;
    let descriptor = Object.getOwnPropertyDescriptor(owner, name);
    while (!descriptor && owner) {
        owner = Object.getPrototypeOf(owner) as object | null;
        if (owner) descriptor = Object.getOwnPropertyDescriptor(owner, name);
    }
    const setterOwner = owner;
    if (!setterOwner || !descriptor?.set) return undefined;
    const original = descriptor.set;
    const wrapped = function (this: unknown, value: unknown): void {
        Reflect.apply(original, this, [value]);
        notifyForTarget(state, this);
    };
    try {
        Object.defineProperty(setterOwner, name, { ...descriptor, set: wrapped });
    } catch {
        return undefined;
    }
    return () => {
        try {
            if (Object.getOwnPropertyDescriptor(setterOwner, name)?.set === wrapped)
                Object.defineProperty(setterOwner, name, descriptor);
        } catch {
            // Leave a page replacement intact if it changed the setter after observation began.
        }
    };
}

function sameSheets(left: readonly CSSStyleSheet[], right: readonly CSSStyleSheet[]): boolean {
    return left.length === right.length && left.every((sheet, index) => sheet === right[index]);
}

function websiteSheets(sheets: readonly CSSStyleSheet[], subscription: Subscription): CSSStyleSheet[] {
    return sheets.filter((sheet) => {
        try {
            const owner = sheet.ownerNode;
            if (owner && subscription.isRendererOwnedNode?.(owner) === true) return false;
            return subscription.isRendererOwnedSheet?.(sheet) !== true;
        } catch {
            return true;
        }
    });
}

function websiteSheetOrderChanged(
    before: readonly CSSStyleSheet[],
    after: readonly CSSStyleSheet[],
    subscription: Subscription,
): boolean {
    return !sameSheets(websiteSheets(before, subscription), websiteSheets(after, subscription));
}

function untrackAdoptedList(state: PatchState, subscription: Subscription, list: object): void {
    const referenceCount = subscription.adoptedListReferenceCounts.get(list) ?? 0;
    if (referenceCount > 1) {
        subscription.adoptedListReferenceCounts.set(list, referenceCount - 1);
        return;
    }
    subscription.adoptedListReferenceCounts.delete(list);
    subscription.adoptedLists.delete(list);
    const subscriptions = state.adoptedLists.get(list);
    subscriptions?.delete(subscription);
    if (subscriptions?.size === 0) state.adoptedLists.delete(list);
}

function trackAdoptedList(state: PatchState, subscription: Subscription, owner: object, value: unknown): void {
    if (!Array.isArray(value)) return;
    const previous = subscription.adoptedListByOwner.get(owner);
    if (previous !== value) {
        if (previous) untrackAdoptedList(state, subscription, previous);
        subscription.adoptedListByOwner.set(owner, value);
        subscription.adoptedListReferenceCounts.set(
            value,
            (subscription.adoptedListReferenceCounts.get(value) ?? 0) + 1,
        );
    }
    let subscriptions = state.adoptedLists.get(value);
    if (!subscriptions) {
        subscriptions = new Set();
        state.adoptedLists.set(value, subscriptions);
    }
    subscriptions.add(subscription);
    subscription.adoptedLists.add(value);
}

function notifyAdoptedListChange(
    subscriptions: Iterable<Subscription>,
    before: readonly CSSStyleSheet[],
    after: readonly CSSStyleSheet[],
): void {
    for (const subscription of subscriptions) {
        if (!subscription.active || subscription.rendererWriteDepth > 0) continue;
        if (!websiteSheetOrderChanged(before, after, subscription)) continue;
        queueMicrotask(() => {
            if (!subscription.active) return;
            try {
                subscription.notify();
            } catch {
                // A notice cannot change the result of the page's stylesheet-list operation.
            }
        });
    }
}

function patchAdoptedListMethod(state: PatchState, prototype: object | undefined, name: string): (() => void) | undefined {
    if (!prototype) return undefined;
    const descriptor = Object.getOwnPropertyDescriptor(prototype, name);
    if (!descriptor || typeof descriptor.value !== "function") return undefined;
    const original = descriptor.value as (...args: unknown[]) => unknown;
    const wrapped = function (this: unknown, ...args: unknown[]): unknown {
        const tracked = Array.isArray(this) ? state.adoptedLists.get(this) : undefined;
        if (!tracked || tracked.size === 0) return Reflect.apply(original, this, args);
        const before = Array.from(this as CSSStyleSheet[]);
        const result = Reflect.apply(original, this, args);
        const after = Array.from(this as CSSStyleSheet[]);
        if (!sameSheets(before, after)) notifyAdoptedListChange([...tracked], before, after);
        return result;
    };
    try {
        Object.defineProperty(prototype, name, { ...descriptor, value: wrapped });
    } catch {
        return undefined;
    }
    return () => {
        try {
            if (Reflect.get(prototype, name) === wrapped) Object.defineProperty(prototype, name, descriptor);
        } catch {
            // Leave a page replacement intact if it changed the method after observation began.
        }
    };
}

function patchAdoptedStyleSheets(state: PatchState, prototype: object | undefined): (() => void) | undefined {
    if (!prototype) return undefined;
    let owner: object | null = prototype;
    let descriptor = Object.getOwnPropertyDescriptor(owner, "adoptedStyleSheets");
    while (!descriptor && owner) {
        owner = Object.getPrototypeOf(owner) as object | null;
        if (owner) descriptor = Object.getOwnPropertyDescriptor(owner, "adoptedStyleSheets");
    }
    if (!owner || !descriptor || state.adoptedOwners.has(owner)) return undefined;
    const adoptedOwner = owner;
    const originalGet = descriptor.get;
    const originalSet = descriptor.set;
    const relatedSubscriptions = (target: unknown) => [...state.subscriptions].filter((subscription) => {
        if (target === subscription.document) return true;
        const host = (target as ShadowRoot | undefined)?.host;
        return host?.ownerDocument === subscription.document;
    });
    const wrappedGet = originalGet && function (this: unknown): CSSStyleSheet[] {
        const value = Reflect.apply(originalGet, this, []) as CSSStyleSheet[];
        for (const subscription of relatedSubscriptions(this)) trackAdoptedList(state, subscription, this as object, value);
        return value;
    };
    const wrappedSet = originalSet && function (this: unknown, value: CSSStyleSheet[]): void {
        const subscriptions = relatedSubscriptions(this);
        const beforeList = originalGet ? Reflect.apply(originalGet, this, []) as CSSStyleSheet[] : undefined;
        const before = Array.from(beforeList ?? []);
        try {
            Reflect.apply(originalSet, this, [value]);
        } catch (error) {
            if (originalGet) {
                try {
                    const currentList = Reflect.apply(originalGet, this, []) as CSSStyleSheet[];
                    for (const subscription of subscriptions)
                        trackAdoptedList(state, subscription, this as object, currentList);
                } catch {
                    // Preserve the native setter's exception if reading the current list also fails.
                }
            }
            throw error;
        }
        const afterList = originalGet ? Reflect.apply(originalGet, this, []) as CSSStyleSheet[] : undefined;
        const after = Array.from(afterList ?? []);
        if (afterList) {
            for (const subscription of subscriptions) trackAdoptedList(state, subscription, this as object, afterList);
        }
        if (!sameSheets(before, after)) notifyAdoptedListChange(subscriptions, before, after);
    };
    try {
        Object.defineProperty(adoptedOwner, "adoptedStyleSheets", {
            ...descriptor,
            get: wrappedGet,
            set: wrappedSet,
        });
    } catch {
        return undefined;
    }
    state.adoptedOwners.add(adoptedOwner);
    return () => {
        try {
            const current = Object.getOwnPropertyDescriptor(adoptedOwner, "adoptedStyleSheets");
            if (current?.get === wrappedGet && current?.set === wrappedSet)
                Object.defineProperty(adoptedOwner, "adoptedStyleSheets", descriptor);
        } catch {
            // Leave a page replacement intact if it changed the setter after observation began.
        }
    };
}

function trackOpenShadowRoots(state: PatchState, subscription: Subscription): void {
    const visit = (root: Document | ShadowRoot) => {
        try {
            trackAdoptedList(state, subscription, root, root.adoptedStyleSheets);
            for (const host of root.querySelectorAll("*")) {
                const shadow = (host as Element).shadowRoot;
                if (shadow?.mode === "open") visit(shadow);
            }
        } catch {
            // Unsupported shadow-tree enumeration does not stop document stylesheet observation.
        }
    };
    visit(subscription.document);
}

function createPatchState(view: Window): PatchState {
    const state: PatchState = {
        subscriptions: new Set(),
        restore: [],
        adoptedLists: new WeakMap(),
        adoptedOwners: new WeakSet(),
    };
    const constructors = view as unknown as {
        CSSStyleSheet?: { prototype: object };
        CSSGroupingRule?: { prototype: object };
        CSSStyleDeclaration?: { prototype: object };
        CSSStyleRule?: { prototype: object };
        Document?: { prototype: object };
        ShadowRoot?: { prototype: object };
        Array?: { prototype: object };
    };
    const prototypes: Array<[object | undefined, string[]]> = [
        [constructors.CSSStyleSheet?.prototype, ["insertRule", "deleteRule", "replace", "replaceSync"]],
        [constructors.CSSGroupingRule?.prototype, ["insertRule", "deleteRule"]],
        [constructors.CSSStyleDeclaration?.prototype, ["setProperty", "removeProperty"]],
    ];
    for (const [prototype, names] of prototypes) {
        for (const name of names) {
            const restore = patchMethod(state, prototype, name);
            if (restore) state.restore.push(restore);
        }
    }
    // Rule declarations can change the computed canvas through shorthand or custom properties.
    const setters: Array<[object | undefined, string[]]> = [
        [constructors.CSSStyleSheet?.prototype, ["disabled"]],
        [constructors.CSSStyleDeclaration?.prototype, Object.getOwnPropertyNames(constructors.CSSStyleDeclaration?.prototype ?? {})],
        [constructors.CSSStyleRule?.prototype, ["selectorText"]],
    ];
    for (const [prototype, names] of setters) {
        for (const name of names) {
            const restore = patchSetter(state, prototype, name);
            if (restore) state.restore.push(restore);
        }
    }
    const restoreAdoptedStyleSheets = patchAdoptedStyleSheets(state, constructors.Document?.prototype);
    if (restoreAdoptedStyleSheets) state.restore.push(restoreAdoptedStyleSheets);
    const restoreShadowAdoptedStyleSheets = patchAdoptedStyleSheets(state, constructors.ShadowRoot?.prototype);
    if (restoreShadowAdoptedStyleSheets) state.restore.push(restoreShadowAdoptedStyleSheets);
    for (const name of ["copyWithin", "fill", "pop", "push", "reverse", "shift", "sort", "splice", "unshift"]) {
        const restore = patchAdoptedListMethod(state, constructors.Array?.prototype, name);
        if (restore) state.restore.push(restore);
    }
    return state;
}

/** Observe successful CSSOM edits to sheets attached to one document. */
export function observeCSSOM(
    document: Document,
    notify: (sheet?: CSSStyleSheet) => void,
    isRendererOwnedNode?: (node: Node) => boolean,
    isRendererOwnedSheet?: (sheet: CSSStyleSheet) => boolean,
): () => void {
    const view = document.defaultView;
    if (!view) return () => {};
    let state = patchStates.get(view);
    if (!state) {
        state = createPatchState(view);
        patchStates.set(view, state);
    }
    const subscription: Subscription = {
        document,
        notify,
        isRendererOwnedNode,
        isRendererOwnedSheet,
        adoptedLists: new Set(),
        adoptedListReferenceCounts: new Map(),
        adoptedListByOwner: new WeakMap(),
        rendererWriteDepth: 0,
        active: true,
    };
    state.subscriptions.add(subscription);
    trackOpenShadowRoots(state, subscription);
    const onRendererWriteStart = () => { subscription.rendererWriteDepth++; };
    const onRendererWriteStop = () => {
        if (subscription.rendererWriteDepth > 0) subscription.rendererWriteDepth--;
    };
    document.addEventListener("website-renderer-output-write-start", onRendererWriteStart);
    document.addEventListener("website-renderer-output-write-stop", onRendererWriteStop);
    let closed = false;
    return () => {
        if (closed) return;
        closed = true;
        subscription.active = false;
        document.removeEventListener("website-renderer-output-write-start", onRendererWriteStart);
        document.removeEventListener("website-renderer-output-write-stop", onRendererWriteStop);
        subscription.rendererWriteDepth = 0;
        state?.subscriptions.delete(subscription);
        for (const list of subscription.adoptedLists) {
            const subscriptions = state?.adoptedLists.get(list);
            subscriptions?.delete(subscription);
            if (subscriptions?.size === 0) state?.adoptedLists.delete(list);
        }
        subscription.adoptedLists.clear();
        subscription.adoptedListReferenceCounts.clear();
        if (state?.subscriptions.size !== 0) return;
        for (const restore of state?.restore.reverse() ?? []) restore();
        patchStates.delete(view);
    };
}
