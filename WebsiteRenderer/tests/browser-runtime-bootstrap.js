(() => {
    const nativeCssRulesGetter =
        Object.getOwnPropertyDescriptor(CSSStyleSheet.prototype, "cssRules")?.get;
    const nativeAdoptedStyleSheetsGetter =
        Object.getOwnPropertyDescriptor(Document.prototype, "adoptedStyleSheets")?.get;
    const getterSampleEvent = "website-renderer-control-native-getter-sample";
    const getterSampleResponseEvent = "website-renderer-control-native-getter-response";
    const maximumAdoptedSheets = 32;
    const maximumRulesPerSheet = 64;
    const maximumRuleTextLength = 512;

    const describeError = (error) => ({
        name: error?.name ?? "Error",
        message: String(error?.message ?? error),
    });

    const readNativeStylesheetState = () => {
        if (typeof nativeCssRulesGetter !== "function" ||
            typeof nativeAdoptedStyleSheetsGetter !== "function") {
            return {complete: false, error: "native-getter-unavailable"};
        }

        try {
            const sheets = Reflect.apply(nativeAdoptedStyleSheetsGetter, document, []);
            const sheetCount = Number(sheets.length);
            const adoptedSheets = [];
            const sampledSheetCount = Math.min(sheetCount, maximumAdoptedSheets);

            for (let index = 0; index < sampledSheetCount; index++) {
                try {
                    const rules = Reflect.apply(nativeCssRulesGetter, sheets[index], []);
                    const ruleCount = Number(rules.length);
                    const sampledRuleCount = Math.min(ruleCount, maximumRulesPerSheet);
                    const ruleTexts = [];
                    let truncated = ruleCount > maximumRulesPerSheet;

                    for (let ruleIndex = 0; ruleIndex < sampledRuleCount; ruleIndex++) {
                        const cssText = String(rules[ruleIndex].cssText);
                        truncated ||= cssText.length > maximumRuleTextLength;
                        ruleTexts.push(cssText.slice(0, maximumRuleTextLength));
                    }

                    adoptedSheets.push({index, ruleCount, ruleTexts, truncated});
                } catch (error) {
                    adoptedSheets.push({index, error: describeError(error)});
                }
            }

            return {
                complete: sheetCount <= maximumAdoptedSheets &&
                    adoptedSheets.every((sheet) => !sheet.truncated && !sheet.error),
                sheetCount,
                adoptedSheets,
            };
        } catch (error) {
            return {complete: false, error: describeError(error)};
        }
    };

    document.addEventListener(getterSampleEvent, (event) => {
        if (typeof event.detail !== "string" || !document.documentElement) {
            return;
        }

        document.dispatchEvent(new CustomEvent(getterSampleResponseEvent, {
            detail: JSON.stringify({
                requestId: event.detail,
                snapshot: readNativeStylesheetState(),
            }),
        }));
    }, true);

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
