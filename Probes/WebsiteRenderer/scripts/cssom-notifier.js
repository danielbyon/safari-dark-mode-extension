/**
 * Runs in the strict fixture's page world so it can see website CSSOM calls.
 * The isolated listener receives a change hint without a stylesheet or data.
 */
(() => {
    const enqueueHint = globalThis.queueMicrotask.bind(globalThis);
    /** @type {(() => void) | undefined} */
    let stop;

    document.addEventListener("website-renderer-cssom-start", () => {
        if (stop || document.documentElement?.dataset.darkreaderMode !== "dynamic") {
            return;
        }
        /** @type {Array<() => void>} */
        const restore = [];
        let pending = false;

        function stopSession() {
            stop = undefined;
            restore.forEach((undo) => undo());
            restore.length = 0;
        }

        /** @param {CSSStyleSheet | null | undefined} sheet */
        function notify(sheet) {
            const owner = sheet?.ownerNode;
            if (!(owner instanceof globalThis.HTMLStyleElement) || owner.id !== "site-cssom" || !owner.isConnected) {
                return;
            }
            pending = true;
            enqueueHint(() => {
                pending = false;
                if (stop === stopSession) {
                    document.dispatchEvent(new globalThis.Event("website-renderer-cssom-change"));
                }
            });
        }

        /**
         * @template Receiver
         * @param {Receiver} prototype
         * @param {string} method
         * @param {(receiver: Receiver) => CSSStyleSheet | null | undefined} sheetFor
         */
        function wrap(prototype, method, sheetFor) {
            const descriptor = Object.getOwnPropertyDescriptor(prototype, method);
            if (!descriptor?.configurable || typeof descriptor.value !== "function") {
                return;
            }
            const native = descriptor.value;
            /**
             * @this {Receiver}
             * @param {...unknown} args
             */
            function wrapped(...args) {
                const result = Reflect.apply(native, this, args);
                if (stop === stopSession && !pending) {
                    try {
                        notify(sheetFor(this));
                    } catch {
                        // A failed hint must leave the native result and the next call usable.
                        pending = false;
                    }
                }
                return result;
            }
            Object.defineProperty(prototype, method, {...descriptor, value: wrapped});
            restore.push(() => {
                const current = Object.getOwnPropertyDescriptor(prototype, method);
                if (current?.value === wrapped && current.configurable === descriptor.configurable &&
                    current.enumerable === descriptor.enumerable && current.writable === descriptor.writable) {
                    Object.defineProperty(prototype, method, descriptor);
                }
            });
        }

        stop = stopSession;
        wrap(globalThis.CSSStyleSheet.prototype, "insertRule", (sheet) => sheet);
        wrap(globalThis.CSSStyleSheet.prototype, "deleteRule", (sheet) => sheet);
        wrap(globalThis.CSSStyleDeclaration.prototype, "setProperty", (style) => style.parentRule?.parentStyleSheet);
        wrap(globalThis.CSSStyleDeclaration.prototype, "removeProperty", (style) => style.parentRule?.parentStyleSheet);
    });

    document.addEventListener("website-renderer-cssom-stop", () => stop?.());
})();
