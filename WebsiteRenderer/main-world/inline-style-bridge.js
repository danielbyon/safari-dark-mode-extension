
(() => {
    const CHANGE_EVENT = "website-renderer-inline-style-change";
    const START_EVENT = "website-renderer-inline-style-start";
    const STOP_EVENT = "website-renderer-inline-style-stop";
    const OUTPUT_WRITE_START_EVENT = "website-renderer-output-write-start";
    const OUTPUT_WRITE_STOP_EVENT = "website-renderer-output-write-stop";
    const declarationOwners = new WeakMap();
    let active = false;
    let rendererWriteDepth = 0;
    let cleanups = [];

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

    function notifyOwner(owner, action, propertyName) {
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
                detail: {action, propertyName},
            }));
        } catch {
            // Hints must not change the native CSSOM result.
        }
    }

    function notify(declaration, action, propertyName) {
        notifyOwner(declarationOwners.get(declaration)?.deref(), action, propertyName);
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
            const result = Reflect.apply(nativeMethod, this, args);
            if (active) {
                notify(this, action, propertyNameFor(args));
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
            if (active && previousStyle !== Reflect.apply(nativeGetAttribute, this, ["style"])) {
                notifyOwner(this, name, null);
            }
            return result;
        };
        replaceDescriptor(prototype, name, descriptor, {...descriptor, value: method});
    }

    function wrapSetter(prototype, name, descriptor, propertyName) {
        const nativeSetter = descriptor.set;
        const setter = function (value) {
            const result = Reflect.apply(nativeSetter, this, [value]);
            if (active) {
                notify(this, "property", propertyName);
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
            wrapStyleAttributeMethod(elementPrototype, "setAttribute");
            wrapStyleAttributeMethod(elementPrototype, "removeAttribute");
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

        const shadowDescriptor = Object.getOwnPropertyDescriptor(globalThis.Element.prototype, "attachShadow");
        if (shadowDescriptor?.value) {
            const nativeAttachShadow = shadowDescriptor.value;
            const attachShadow = function (options) {
                const root = Reflect.apply(nativeAttachShadow, this, [options]);
                if (active && options?.mode === "open") {
                    seedOpenTree(root);
                }
                return root;
            };
            replaceDescriptor(globalThis.Element.prototype, "attachShadow", shadowDescriptor,
                {...shadowDescriptor, value: attachShadow});
        }
    }

    function start() {
        if (active || typeof WeakRef !== "function") {
            return;
        }
        active = true;
        try {
            installWrappers();
            seedOpenTree(document);
        } catch {
            stop();
        }
    }

    function stop() {
        if (!active) {
            return;
        }
        active = false;
        rendererWriteDepth = 0;
        for (const cleanup of cleanups.splice(0).reverse()) {
            try {
                cleanup();
            } catch {
                // A page replacement must not prevent the other wrappers from retiring.
            }
        }
    }

    document.addEventListener(START_EVENT, start);
    document.addEventListener(STOP_EVENT, stop);
    document.addEventListener(OUTPUT_WRITE_START_EVENT, () => {
        if (active) {
            rendererWriteDepth++;
        }
    });
    document.addEventListener(OUTPUT_WRITE_STOP_EVENT, () => {
        if (active && rendererWriteDepth > 0) {
            rendererWriteDepth--;
        }
    });
})();
