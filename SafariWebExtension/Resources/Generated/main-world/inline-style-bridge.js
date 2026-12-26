
(() => {
    const CHANGE_EVENT = "website-renderer-inline-style-change";
    const STOP_EVENT = "website-renderer-inline-style-stop";
    const OUTPUT_WRITE_START_EVENT = "website-renderer-output-write-start";
    const OUTPUT_WRITE_STOP_EVENT = "website-renderer-output-write-stop";
    const STYLESHEET_REPLACED_EVENT = "website-renderer-stylesheet-replaced";
    const CSSOM_CHANGE_EVENT = "website-renderer-cssom-change";
    const OPEN_SHADOW_ROOT_EVENT = "website-renderer-open-shadow-root";
    const declarationOwners = new WeakMap();
    const adoptedListOwners = new WeakMap();
    const adoptedDescriptorOwners = new WeakSet();
    const adoptedListProxyStateKey = Symbol.for("websiteRenderer.adoptedStyleSheetsProxyState");
    const adoptedListProxyHost = document.defaultView ?? globalThis;
    let adoptedListProxyState = adoptedListProxyHost[adoptedListProxyStateKey];
    if (!adoptedListProxyState?.proxiesBySource || !adoptedListProxyState?.sourceByProxy ||
        !adoptedListProxyState?.mutationDepth) {
        adoptedListProxyState = {
            proxiesBySource: new WeakMap(),
            sourceByProxy: new WeakMap(),
            mutationDepth: new WeakMap(),
            current: undefined,
        };
        try {
            Object.defineProperty(adoptedListProxyHost, adoptedListProxyStateKey, {
                configurable: true,
                value: adoptedListProxyState,
            });
        } catch {
            // The current script can still observe lists if the page prevents state sharing.
        }
    }
    const nativePromiseThen = globalThis.Promise?.prototype?.then;
    let nativeElementGetAttribute;
    let active = false;
    let rendererWriteDepth = 0;
    let bridgeGeneration = 0;
    let cleanups = [];
    let adoptedListNotificationLifetime;

    function sameDescriptor(current, owned) {
        return current && current.value === owned.value && current.get === owned.get &&
            current.set === owned.set && current.writable === owned.writable &&
            current.enumerable === owned.enumerable && current.configurable === owned.configurable;
    }

    function replaceDescriptor(prototype, name, original, replacement) {
        if (!original?.configurable) {
            return;
        }
        try {
            Object.defineProperty(prototype, name, replacement);
        } catch {
            return;
        }
        cleanups.push(() => {
            const current = Object.getOwnPropertyDescriptor(prototype, name);
            if (sameDescriptor(current, replacement)) {
                Object.defineProperty(prototype, name, original);
            }
        });
    }

    function bindDeclaration(element) {
        if (!active || typeof WeakRef !== "function") {
            return;
        }
        try {
            const declaration = element.style;
            if (declaration) {
                declarationOwners.set(declaration, new WeakRef(element));
            }
        } catch {
            // Some host elements expose declarations that cannot be read yet.
        }
    }

    function seedOpenTree(root) {
        if (!root) {
            return;
        }
        try {
            const sheets = root.adoptedStyleSheets;
            if (globalThis.Array.isArray(sheets)) adoptedListOwners.set(sheets, root);
        } catch {
            // Some roots do not expose adopted stylesheets.
        }
        if (root.nodeType === 1) {
            bindDeclaration(root);
        }
        for (const element of root.querySelectorAll?.("*") ?? []) {
            bindDeclaration(element);
            if (element.shadowRoot) {
                seedOpenTree(element.shadowRoot);
            }
        }
    }

    function notifyOwner(owner, action, propertyName, beforeStyle, afterStyle) {
        if (!active || rendererWriteDepth > 0) {
            return;
        }
        if (!owner) {
            return;
        }
        try {
            owner.dispatchEvent(new globalThis.CustomEvent(CHANGE_EVENT, {
                bubbles: true,
                composed: true,
                detail: {action, propertyName, beforeStyle, afterStyle},
            }));
        } catch {
            // Hints must not change the native CSSOM result.
        }
    }

    function readStyleAttribute(owner) {
        if (!owner || typeof nativeElementGetAttribute !== "function") {
            return undefined;
        }
        try {
            return Reflect.apply(nativeElementGetAttribute, owner, ["style"]);
        } catch {
            return undefined;
        }
    }

    function notify(declaration, action, propertyName, beforeStyle, afterStyle) {
        notifyOwner(declarationOwners.get(declaration)?.deref(), action, propertyName, beforeStyle, afterStyle);
    }

function nodePath(root, node) {
    const path = [];
    for (let current = node; current && current !== root; current = current.parentNode) {
        const parent = current.parentNode;
        if (!parent) return undefined;
        const index = globalThis.Array.prototype.indexOf.call(parent.childNodes, current);
        if (index < 0) return undefined;
        path.unshift(index);
    }
    return node === root || (path.length > 0 && node.getRootNode?.() === root) ? path : undefined;
}

function rootAddress(root) {
    if (root === document) return {root: "document"};
    const hostPaths = [];
    let current = root;
    while (current !== document && hostPaths.length < 256) {
        if (!current || current.mode !== "open" || current.host?.ownerDocument !== document) return undefined;
        const parent = current.host.getRootNode?.();
        const hostPath = parent && nodePath(parent, current.host);
        if (!hostPath) return undefined;
        hostPaths.unshift(hostPath);
        current = parent;
    }
    if (current !== document || hostPaths.length === 0) return undefined;
    return hostPaths.length === 1
        ? {root: "shadow", hostPath: hostPaths[0]}
        : {root: "shadow", rootPath: hostPaths};
}

function stylesheetAddress(sheet) {
    try {
        const owner = sheet?.ownerNode;
        if (owner) {
            const root = owner.getRootNode?.();
            const address = rootAddress(root);
            const ownerPath = address && nodePath(root, owner);
            if (address && ownerPath) return {...address, ownerPath};
        }

        const find = (root) => {
            const address = rootAddress(root);
            if (!address) return undefined;
            const adoptedIndex = globalThis.Array.from(root.adoptedStyleSheets ?? []).indexOf(sheet);
            if (adoptedIndex >= 0) return {...address, adoptedIndex};
            for (const node of root.querySelectorAll?.("style,link") ?? []) {
                if (node.sheet === sheet) {
                    const ownerPath = nodePath(root, node);
                    if (ownerPath) return {...address, ownerPath};
                }
            }
            for (const host of root.querySelectorAll?.("*") ?? []) {
                const shadow = host.shadowRoot;
                const nested = shadow?.mode === "open" ? find(shadow) : undefined;
                if (nested) return nested;
            }
            return undefined;
        };
        return find(document);
    } catch {
        return undefined;
    }
}

function notifyStylesheetReplacement(sheet, invocationGeneration) {
    if (!active || bridgeGeneration !== invocationGeneration) {
        return;
    }
    try {
        document.dispatchEvent(new globalThis.CustomEvent(STYLESHEET_REPLACED_EVENT, {
            detail: {address: stylesheetAddress(sheet)},
        }));
    } catch {
        // Renderer refresh is a hint and cannot change a successful page replacement.
    }
}

function notifyCSSOMChange(detail, invocationGeneration) {
    if (!active || rendererWriteDepth > 0 || bridgeGeneration !== invocationGeneration) return;
    try {
        const sheet = detail?.sheet;
        const addressed = sheet ? {address: stylesheetAddress(sheet)} : detail;
        document.dispatchEvent(new globalThis.CustomEvent(CSSOM_CHANGE_EVENT, {detail: addressed}));
    } catch {
        // A notification cannot change the result of the page's CSSOM operation.
    }
}

function stylesheetForTarget(target) {
    try {
        return target?.parentStyleSheet ?? target?.parentRule?.parentStyleSheet ??
            (globalThis.CSSStyleSheet && target instanceof globalThis.CSSStyleSheet ? target : undefined);
    } catch {
        return undefined;
    }
}

function wrapStylesheetMethod(prototype, name) {
    if (!prototype) return;
    const descriptor = Object.getOwnPropertyDescriptor(prototype, name);
    if (!descriptor?.configurable || typeof descriptor.value !== "function") return;
    const nativeMethod = descriptor.value;
    const method = function (...args) {
        const shouldNotify = active && rendererWriteDepth === 0;
        const invocationGeneration = bridgeGeneration;
        const result = Reflect.apply(nativeMethod, this, args);
        if (shouldNotify) {
            const sheet = stylesheetForTarget(this);
            if (sheet) notifyCSSOMChange({sheet}, invocationGeneration);
        }
        return result;
    };
    replaceDescriptor(prototype, name, descriptor, {...descriptor, value: method});
}

function wrapStylesheetSetter(prototype, name) {
    let owner = prototype;
    let descriptor = owner && Object.getOwnPropertyDescriptor(owner, name);
    while (!descriptor && owner) {
        owner = Object.getPrototypeOf(owner);
        if (owner) descriptor = Object.getOwnPropertyDescriptor(owner, name);
    }
    if (!owner || !descriptor?.configurable || !descriptor.set) return;
    const nativeSetter = descriptor.set;
    const setter = function (value) {
        const shouldNotify = active && rendererWriteDepth === 0;
        const invocationGeneration = bridgeGeneration;
        const result = Reflect.apply(nativeSetter, this, [value]);
        if (shouldNotify) {
            const sheet = stylesheetForTarget(this);
            if (sheet) notifyCSSOMChange({sheet}, invocationGeneration);
        }
        return result;
    };
    replaceDescriptor(owner, name, descriptor, {...descriptor, set: setter});
}

function sameStylesheetList(left, right) {
    return left.length === right.length && left.every((sheet, index) => sheet === right[index]);
}

function adoptedListMutationDepth(source) {
    return adoptedListProxyState.mutationDepth.get(source) ?? 0;
}

function reportAdoptedListMutation(source, before) {
    try {
        if (!before || sameStylesheetList(before, globalThis.Array.from(source))) return;
        const lifetime = adoptedListProxyState.current;
        if (!lifetime?.active || lifetime.rendererWriteDepth > 0 || typeof lifetime.notify !== "function") return;
        lifetime.notify();
    } catch {
        // Observation must not change the result of a website's array operation.
    }
}

/** Keep the live array identity stable while reporting direct edits to the active observer. */
function proxyAdoptedList(owner, source) {
    if (!globalThis.Array.isArray(source)) return source;
    const existingSource = adoptedListProxyState.sourceByProxy.get(source);
    if (existingSource) {
        adoptedListOwners.set(source, owner);
        adoptedListOwners.set(existingSource, owner);
        return source;
    }
    let proxy = adoptedListProxyState.proxiesBySource.get(source);
    if (!proxy) {
        proxy = new globalThis.Proxy(source, {
            set(target, property, value) {
                const lifetime = adoptedListProxyState.current;
                const shouldObserve = lifetime?.active && lifetime.rendererWriteDepth === 0 &&
                    adoptedListMutationDepth(target) === 0;
                const before = shouldObserve ? globalThis.Array.from(target) : undefined;
                try {
                    return Reflect.set(target, property, value, target);
                } finally {
                    reportAdoptedListMutation(target, before);
                }
            },
            deleteProperty(target, property) {
                const lifetime = adoptedListProxyState.current;
                const shouldObserve = lifetime?.active && lifetime.rendererWriteDepth === 0 &&
                    adoptedListMutationDepth(target) === 0;
                const before = shouldObserve ? globalThis.Array.from(target) : undefined;
                try {
                    return Reflect.deleteProperty(target, property);
                } finally {
                    reportAdoptedListMutation(target, before);
                }
            },
        });
        adoptedListProxyState.proxiesBySource.set(source, proxy);
        adoptedListProxyState.sourceByProxy.set(proxy, source);
    }
    adoptedListOwners.set(source, owner);
    adoptedListOwners.set(proxy, owner);
    return proxy;
}

function wrapAdoptedStyleSheets(prototype) {
    let owner = prototype;
    let descriptor = owner && Object.getOwnPropertyDescriptor(owner, "adoptedStyleSheets");
    while (!descriptor && owner) {
        owner = Object.getPrototypeOf(owner);
        if (owner) descriptor = Object.getOwnPropertyDescriptor(owner, "adoptedStyleSheets");
    }
    if (!owner || !descriptor || adoptedDescriptorOwners.has(owner)) return;
    const nativeGetter = descriptor.get;
    const nativeSetter = descriptor.set;
    const getter = nativeGetter && function () {
        const sheets = Reflect.apply(nativeGetter, this, []);
        return active ? proxyAdoptedList(this, sheets) : sheets;
    };
    const setter = nativeSetter && function (value) {
        const shouldNotify = active && rendererWriteDepth === 0;
        const invocationGeneration = bridgeGeneration;
        const before = nativeGetter ? globalThis.Array.from(Reflect.apply(nativeGetter, this, [])) : [];
        const result = Reflect.apply(nativeSetter, this, [value]);
        const after = nativeGetter ? Reflect.apply(nativeGetter, this, []) : [];
        if (active && globalThis.Array.isArray(after)) adoptedListOwners.set(after, this);
        if (shouldNotify && !sameStylesheetList(before, globalThis.Array.from(after))) {
            notifyCSSOMChange({}, invocationGeneration);
        }
        return result;
    };
    replaceDescriptor(owner, "adoptedStyleSheets", descriptor, {...descriptor, get: getter, set: setter});
    adoptedDescriptorOwners.add(owner);
}

function wrapAdoptedListMethod(prototype, name) {
    if (!prototype) return;
    const descriptor = Object.getOwnPropertyDescriptor(prototype, name);
    if (!descriptor?.configurable || typeof descriptor.value !== "function") return;
    const nativeMethod = descriptor.value;
    const method = function (...args) {
        const owner = active ? adoptedListOwners.get(this) : undefined;
        const source = adoptedListProxyState.sourceByProxy.get(this) ?? this;
        const before = owner && rendererWriteDepth === 0 ? globalThis.Array.from(this) : undefined;
        const depth = adoptedListMutationDepth(source);
        adoptedListProxyState.mutationDepth.set(source, depth + 1);
        let result;
        try {
            result = Reflect.apply(nativeMethod, this, args);
        } finally {
            if (depth === 0) adoptedListProxyState.mutationDepth.delete(source);
            else adoptedListProxyState.mutationDepth.set(source, depth);
            reportAdoptedListMutation(source, before);
        }
        return result;
    };
    replaceDescriptor(prototype, name, descriptor, {...descriptor, value: method});
}

function notifyOpenShadowRoot(root, invocationGeneration) {
    if (!active || bridgeGeneration !== invocationGeneration) return;
    try {
        document.dispatchEvent(new globalThis.CustomEvent(OPEN_SHADOW_ROOT_EVENT, {
            detail: {address: rootAddress(root)},
        }));
    } catch {
        // A shadow-root notice cannot change the result of attachShadow.
    }
}

function wrapStylesheetReplace(prototype) {
    const descriptor = Object.getOwnPropertyDescriptor(prototype, "replace");
    if (!descriptor?.configurable || typeof descriptor.value !== "function" ||
        typeof nativePromiseThen !== "function") {
        return;
    }
    const nativeReplace = descriptor.value;
    const replace = function (...args) {
        const notifyOnSuccess = active && rendererWriteDepth === 0;
        const invocationGeneration = bridgeGeneration;
        const sheet = this;
        const nativePromise = Reflect.apply(nativeReplace, this, args);
        if (!notifyOnSuccess) {
            return nativePromise;
        }
        return Reflect.apply(nativePromiseThen, nativePromise, [
            (value) => {
                notifyStylesheetReplacement(sheet, invocationGeneration);
                return value;
            },
            (reason) => {
                throw reason;
            },
        ]);
    };
    replaceDescriptor(prototype, "replace", descriptor, {...descriptor, value: replace});
}

    function wrapStyleGetter(prototype) {
        const descriptor = Object.getOwnPropertyDescriptor(prototype, "style");
        if (!descriptor?.get) {
            return;
        }
        const nativeGetter = descriptor.get;
        const getter = function () {
            const declaration = Reflect.apply(nativeGetter, this, []);
            if (active && declaration) {
                declarationOwners.set(declaration, new WeakRef(this));
            }
            return declaration;
        };
        replaceDescriptor(prototype, "style", descriptor, {...descriptor, get: getter});
    }

    function wrapMethod(prototype, name, action, propertyNameFor) {
        const descriptor = Object.getOwnPropertyDescriptor(prototype, name);
        if (!descriptor?.configurable || typeof descriptor.value !== "function") {
            return;
        }
        const nativeMethod = descriptor.value;
        const method = function (...args) {
            const shouldNotifyCSSOM = active && rendererWriteDepth === 0;
            const invocationGeneration = bridgeGeneration;
            const owner = declarationOwners.get(this)?.deref();
            const beforeStyle = active ? readStyleAttribute(owner) : undefined;
            const result = Reflect.apply(nativeMethod, this, args);
            if (active) {
                notify(this, action, propertyNameFor(args), beforeStyle, readStyleAttribute(owner));
            }
            if (shouldNotifyCSSOM) {
                const sheet = stylesheetForTarget(this);
                if (sheet) notifyCSSOMChange({sheet}, invocationGeneration);
            }
            return result;
        };
        replaceDescriptor(prototype, name, descriptor, {...descriptor, value: method});
    }

    function wrapStyleAttributeMethod(prototype, name) {
        const descriptor = Object.getOwnPropertyDescriptor(prototype, name);
        if (!descriptor?.configurable || typeof descriptor.value !== "function") {
            return;
        }
        const nativeMethod = descriptor.value;
        const nativeGetAttribute = Object.getOwnPropertyDescriptor(prototype, "getAttribute")?.value;
        const method = function (...args) {
            if (!active || typeof nativeGetAttribute !== "function") {
                return Reflect.apply(nativeMethod, this, args);
            }

            let previousStyle;
            try {
                previousStyle = Reflect.apply(nativeGetAttribute, this, ["style"]);
            } catch {
                return Reflect.apply(nativeMethod, this, args);
            }

            const result = Reflect.apply(nativeMethod, this, args);
            const currentStyle = Reflect.apply(nativeGetAttribute, this, ["style"]);
            if (active && previousStyle !== currentStyle) {
                notifyOwner(this, name, null, previousStyle, currentStyle);
            }
            return result;
        };
        replaceDescriptor(prototype, name, descriptor, {...descriptor, value: method});
    }

    function wrapSetter(prototype, name, descriptor, propertyName) {
        const nativeSetter = descriptor.set;
        const setter = function (value) {
            const shouldNotifyCSSOM = active && rendererWriteDepth === 0;
            const invocationGeneration = bridgeGeneration;
            const owner = declarationOwners.get(this)?.deref();
            const beforeStyle = active ? readStyleAttribute(owner) : undefined;
            const result = Reflect.apply(nativeSetter, this, [value]);
            if (active) {
                notify(this, "property", propertyName, beforeStyle, readStyleAttribute(owner));
            }
            if (shouldNotifyCSSOM) {
                const sheet = stylesheetForTarget(this);
                if (sheet) notifyCSSOMChange({sheet}, invocationGeneration);
            }
            return result;
        };
        replaceDescriptor(prototype, name, descriptor, {...descriptor, set: setter});
    }

    function cssNameFromIDL(name) {
        if (name === "cssFloat") {
            return "float";
        }
        if (name === "cssText") {
            return null;
        }
        return name.replace(/[A-Z]/g, (letter) => `-${letter.toLowerCase()}`);
    }

    function installWrappers() {
        const elementTypes = [globalThis.HTMLElement, globalThis.SVGElement, globalThis.MathMLElement];
        for (const type of elementTypes) {
            if (type?.prototype) {
                wrapStyleGetter(type.prototype);
            }
        }

        const elementPrototype = globalThis.Element?.prototype;
        if (elementPrototype) {
            nativeElementGetAttribute = Object.getOwnPropertyDescriptor(elementPrototype, "getAttribute")?.value;
            wrapStyleAttributeMethod(elementPrototype, "setAttribute");
            wrapStyleAttributeMethod(elementPrototype, "removeAttribute");
            wrapStyleAttributeMethod(elementPrototype, "toggleAttribute");
        }

        const declarationPrototype = globalThis.CSSStyleDeclaration?.prototype;
        if (declarationPrototype) {
            wrapMethod(declarationPrototype, "setProperty", "setProperty", (args) =>
                typeof args[0] === "string" ? args[0] : null);
            wrapMethod(declarationPrototype, "removeProperty", "removeProperty", (args) =>
                typeof args[0] === "string" ? args[0] : null);
            const cssText = Object.getOwnPropertyDescriptor(declarationPrototype, "cssText");
            if (cssText?.set) {
                wrapSetter(declarationPrototype, "cssText", cssText, null);
            }
            for (let prototype = declarationPrototype; prototype && prototype !== Object.prototype;
                prototype = Object.getPrototypeOf(prototype)) {
                for (const [name, descriptor] of Object.entries(Object.getOwnPropertyDescriptors(prototype))) {
                    if (name !== "cssText" && descriptor.set) {
                        wrapSetter(prototype, name, descriptor, cssNameFromIDL(name));
                    }
                }
            }
        }

        const stylesheetPrototype = globalThis.CSSStyleSheet?.prototype;
        wrapStylesheetReplace(stylesheetPrototype);
        for (const name of ["insertRule", "deleteRule", "replaceSync"]) {
            wrapStylesheetMethod(stylesheetPrototype, name);
        }
        const groupingPrototype = globalThis.CSSGroupingRule?.prototype;
        for (const name of ["insertRule", "deleteRule"]) {
            wrapStylesheetMethod(groupingPrototype, name);
        }
        wrapStylesheetSetter(stylesheetPrototype, "disabled");
        wrapStylesheetSetter(globalThis.CSSStyleRule?.prototype, "selectorText");

        wrapAdoptedStyleSheets(globalThis.Document?.prototype);
        wrapAdoptedStyleSheets(globalThis.ShadowRoot?.prototype);
        for (const name of ["copyWithin", "fill", "pop", "push", "reverse", "shift", "sort", "splice", "unshift"]) {
            wrapAdoptedListMethod(globalThis.Array?.prototype, name);
        }

        const shadowDescriptor = Object.getOwnPropertyDescriptor(globalThis.Element.prototype, "attachShadow");
        if (shadowDescriptor?.value) {
            const nativeAttachShadow = shadowDescriptor.value;
            const attachShadow = function (options) {
                const root = Reflect.apply(nativeAttachShadow, this, [options]);
                if (active && options?.mode === "open") {
                    seedOpenTree(root);
                    notifyOpenShadowRoot(root, bridgeGeneration);
                }
                return root;
            };
            replaceDescriptor(globalThis.Element.prototype, "attachShadow", shadowDescriptor,
                {...shadowDescriptor, value: attachShadow});
        }
    }

    function registerListener(type, listener) {
        document.addEventListener(type, listener);
        cleanups.push(() => document.removeEventListener(type, listener));
    }

    // Each execution owns one bridge lifetime. A later host execution creates
    // the next lifetime; a DOM event cannot reactivate this instance.
    function install() {
        if (active || typeof WeakRef !== "function") {
            return;
        }
        active = true;
        bridgeGeneration++;
        const lifetime = {
            generation: bridgeGeneration,
            active: true,
            rendererWriteDepth: 0,
            notify() {
                if (active && lifetime.active && bridgeGeneration === lifetime.generation) {
                    notifyCSSOMChange({}, lifetime.generation);
                }
            },
        };
        adoptedListNotificationLifetime = lifetime;
        adoptedListProxyState.current = lifetime;
        try {
            installWrappers();
            seedOpenTree(document);
            registerListener(STOP_EVENT, stop);
            registerListener(OUTPUT_WRITE_START_EVENT, () => {
                if (active) {
                    rendererWriteDepth++;
                    lifetime.rendererWriteDepth = rendererWriteDepth;
                }
            });
            registerListener(OUTPUT_WRITE_STOP_EVENT, () => {
                if (active && rendererWriteDepth > 0) {
                    rendererWriteDepth--;
                    lifetime.rendererWriteDepth = rendererWriteDepth;
                }
            });
        } catch {
            stop();
        }
    }

    function stop() {
        if (!active) {
            return;
        }
        active = false;
        bridgeGeneration++;
        if (adoptedListNotificationLifetime) adoptedListNotificationLifetime.active = false;
        if (adoptedListProxyState.current === adoptedListNotificationLifetime) {
            adoptedListProxyState.current = undefined;
        }
        rendererWriteDepth = 0;
        for (const cleanup of cleanups.splice(0).reverse()) {
            try {
                cleanup();
            } catch {
                // A page replacement must not prevent the other wrappers from retiring.
            }
        }
    }

    install();
})();
