(() => {
    const target = document.getElementById("target");
    const retained = document.getElementById("retained");
    if (!target || !retained || !globalThis.WebsiteRenderer) {
        document.documentElement.dataset.rendererControlError = "runtime-unavailable";
        globalThis.webkit.messageHandlers.rendererControlReady.postMessage({
            ok: false,
            error: document.documentElement.dataset.rendererControlError,
        });
        return;
    }

    let inlineNotifications = 0;
    document.addEventListener("website-renderer-inline-style-change", (event) => {
        if (event.target === target) {
            inlineNotifications++;
            target.setAttribute("data-inline-bridge-owner", target.id);
        }
    }, true);

    try {
        let enabled = false;
        let finishAsyncOutput;
        const asyncOutputComplete = new Promise((resolve) => {
            finishAsyncOutput = resolve;
        });
        const renderer = {
            enable() {
                enabled = true;
                target.style.setProperty("color", "rgb(100, 110, 120)", "important");
                setTimeout(() => {
                    target.style.setProperty(
                        "--darkreader-inline-color",
                        "rgb(100, 110, 120)",
                        "important",
                    );
                    finishAsyncOutput();
                }, 0);
            },
            disable() {
                enabled = false;
                target.style.removeProperty("--darkreader-inline-color");
                target.style.setProperty("color", "rgb(10, 20, 30)", "important");
            },
    refreshStylesheets(sheets) {
      const root = document.documentElement;
      const count = Number(root.dataset.rendererReplacementRefreshCount ?? "0") + 1;
      root.dataset.rendererReplacementRefreshCount = String(count);
      root.dataset.rendererReplacementSheetCount = String(sheets.length);
    },
            isEnabled() {
                return enabled;
            },
        outputOwnership: {
            isOwnedNode: () => false,
            ownsAttribute: () => false,
            ownsStyleProperty: (element, propertyName) => element === target && propertyName === "color",
            clear() {},
        },
        };
        const effect = globalThis.WebsiteRenderer.createAppliedEffect({
            document,
            renderer,
            isCurrent: () => true,
        });
        document.addEventListener("website-renderer-control-disable", () => {
            effect.dispose();
            document.documentElement.dataset.rendererControlDisabled =
                String(!renderer.isEnabled());
        }, {once: true});
        let detachedLease;
        document.addEventListener("website-renderer-control-detached-start", () => {
            detachedLease = globalThis.WebsiteRenderer.createInlineStyleLease({
                document,
                isCurrent: () => true,
            outputOwnership: {
                ownsStyleProperty: (element, propertyName) => element === retained && propertyName === "color",
            },
            });
        }, {once: true});
        globalThis.runDetachedLeaseControl = () => {
            retained.style.setProperty("color", "rgb(10, 20, 30)", "important");
            detachedLease.restoreLatest();
            detachedLease.dispose();
            document.documentElement.dataset.detachedLeaseDisposed = "true";
            return {
                disposed: document.documentElement.dataset.detachedLeaseDisposed === "true",
                value: retained.style.getPropertyValue("color"),
                priority: retained.style.getPropertyPriority("color"),
            };
        };
        asyncOutputComplete.then(() => {
            document.documentElement.dataset.rendererOutputFeedback = String(inlineNotifications);
            document.documentElement.dataset.rendererAsyncOutputComplete = "true";
            document.documentElement.dataset.rendererControlReady = "yes";
            globalThis.webkit.messageHandlers.rendererControlReady.postMessage({ok: true});
        });
    } catch {
        document.documentElement.dataset.rendererControlError = "renderer-start-failed";
        globalThis.webkit.messageHandlers.rendererControlReady.postMessage({
            ok: false,
            error: document.documentElement.dataset.rendererControlError,
        });
    }
})();
