interface Subscription {
    document: Document;
    notify: () => void;
    isRendererOwnedNode?: (node: Node) => boolean;
    isRendererOwnedSheet?: (sheet: CSSStyleSheet) => boolean;
}

interface PatchState {
    subscriptions: Set<Subscription>;
    restore: Array<() => void>;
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

function belongsToDocument(document: Document, sheet: CSSStyleSheet): boolean {
    if (Array.from(document.styleSheets).includes(sheet)) return true;
    return Array.from(document.adoptedStyleSheets ?? []).includes(sheet);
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
            if (!belongsToDocument(subscription.document, sheet)) continue;
            const owner = sheet.ownerNode;
            if (owner && subscription.isRendererOwnedNode?.(owner) === true) continue;
            if (subscription.isRendererOwnedSheet?.(sheet) === true) continue;
            subscription.notify();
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

function patchAdoptedStyleSheets(state: PatchState, prototype: object | undefined): (() => void) | undefined {
    if (!prototype) return undefined;
    const descriptor = Object.getOwnPropertyDescriptor(prototype, "adoptedStyleSheets");
    if (!descriptor?.set) return undefined;
    const original = descriptor.set;
    const wrapped = function (this: unknown, value: CSSStyleSheet[]): void {
        const document = this as Document;
        const before = Array.from(document.adoptedStyleSheets ?? []);
        Reflect.apply(original, this, [value]);
        const after = Array.from(document.adoptedStyleSheets ?? []);
        const changed = [
            ...before.filter((sheet) => !after.includes(sheet)),
            ...after.filter((sheet) => !before.includes(sheet)),
        ];
        if (changed.length === 0) return;
        queueMicrotask(() => {
            for (const subscription of state.subscriptions) {
                if (subscription.document !== document) continue;
                try {
                    const websiteChange = changed.some((sheet) => {
                        const owner = sheet.ownerNode;
                        if (owner && subscription.isRendererOwnedNode?.(owner) === true) return false;
                        return subscription.isRendererOwnedSheet?.(sheet) !== true;
                    });
                    if (websiteChange) subscription.notify();
                } catch {
                    // A notice cannot change the result of the page's stylesheet adoption.
                }
            }
        });
    };
    try {
        Object.defineProperty(prototype, "adoptedStyleSheets", { ...descriptor, set: wrapped });
    } catch {
        return undefined;
    }
    return () => {
        try {
            if (Object.getOwnPropertyDescriptor(prototype, "adoptedStyleSheets")?.set === wrapped)
                Object.defineProperty(prototype, "adoptedStyleSheets", descriptor);
        } catch {
            // Leave a page replacement intact if it changed the setter after observation began.
        }
    };
}

function createPatchState(view: Window): PatchState {
    const state: PatchState = { subscriptions: new Set(), restore: [] };
    const constructors = view as unknown as {
        CSSStyleSheet?: { prototype: object };
        CSSGroupingRule?: { prototype: object };
        CSSStyleDeclaration?: { prototype: object };
        CSSStyleRule?: { prototype: object };
        Document?: { prototype: object };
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
    return state;
}

/** Observe successful CSSOM edits to sheets attached to one document. */
export function observeCSSOM(
    document: Document,
    notify: () => void,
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
    const subscription = { document, notify, isRendererOwnedNode, isRendererOwnedSheet };
    state.subscriptions.add(subscription);
    let closed = false;
    return () => {
        if (closed) return;
        closed = true;
        state?.subscriptions.delete(subscription);
        if (state?.subscriptions.size !== 0) return;
        for (const restore of state?.restore.reverse() ?? []) restore();
        patchStates.delete(view);
    };
}
