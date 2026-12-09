(() => {
    const report = (result) => {
        globalThis.webkit.messageHandlers.rendererNativeControl.postMessage(result);
    };

    globalThis.runRendererNativeControl = () => {
        (async () => {
        const document = globalThis.document;
        const renderer = globalThis.DarkReader;
        const target = document.getElementById("actual-target");
        const websiteStyle = document.getElementById("actual-website-style");
        if (!renderer || !target || !websiteStyle || !globalThis.WebsiteRenderer) {
            throw new Error("Actual renderer browser fixture did not start");
        }

        const websiteSheet = websiteStyle.sheet;
        const websiteRules = [...websiteSheet.cssRules].map((rule) => rule.cssText);
        if (!globalThis.CSSStyleSheet || !("adoptedStyleSheets" in document)) {
            throw new Error("Native adopted stylesheet lists are unavailable in this WebKit runtime");
        }
        const nativeDescriptors = globalThis.__websiteRendererNativeDescriptors;
        const nativeReplace = nativeDescriptors?.nativeReplace;
        const nativeReplaceBaseline = nativeDescriptors?.replaceBaseline?.value;
        const nativeSetProperty = nativeDescriptors?.setProperty?.value;
        const nativeCssRulesGetter = nativeDescriptors?.cssRulesGetter;
        const nativeAdoptedStyleSheetsGetter = nativeDescriptors?.adoptedStyleSheetsGetter;
        if (typeof nativeReplace !== "function" || typeof nativeReplaceBaseline !== "function" ||
            typeof nativeSetProperty !== "function" || typeof nativeCssRulesGetter !== "function" ||
            typeof nativeAdoptedStyleSheetsGetter !== "function") {
            throw new Error("The WebKit fixture did not capture native descriptors before bridge installation");
        }
        const getterSampleEvent = "website-renderer-control-native-getter-sample";
        const getterSampleResponseEvent = "website-renderer-control-native-getter-response";
        let getterSampleSequence = 0;
        const describeGetterError = (error) => ({
            name: error?.name ?? "Error",
            message: String(error?.message ?? error),
        });
        const readNativeStylesheetState = () => {
            try {
                const sheets = Reflect.apply(nativeAdoptedStyleSheetsGetter, document, []);
                const sheetCount = Number(sheets.length);
                const adoptedSheets = [];
                const sampledSheetCount = Math.min(sheetCount, 32);

                for (let index = 0; index < sampledSheetCount; index++) {
                    try {
                        const rules = Reflect.apply(nativeCssRulesGetter, sheets[index], []);
                        const ruleCount = Number(rules.length);
                        const sampledRuleCount = Math.min(ruleCount, 64);
                        const ruleTexts = [];
                        let truncated = ruleCount > 64;

                        for (let ruleIndex = 0; ruleIndex < sampledRuleCount; ruleIndex++) {
                            const cssText = String(rules[ruleIndex].cssText);
                            truncated ||= cssText.length > 512;
                            ruleTexts.push(cssText.slice(0, 512));
                        }

                        adoptedSheets.push({index, ruleCount, ruleTexts, truncated});
                    } catch (error) {
                        adoptedSheets.push({index, error: describeGetterError(error)});
                    }
                }

                return {
                    complete: sheetCount <= 32 &&
                        adoptedSheets.every((sheet) => !sheet.truncated && !sheet.error),
                    sheetCount,
                    adoptedSheets,
                };
            } catch (error) {
                return {complete: false, error: describeGetterError(error)};
            }
        };
        const sampleNativeGetters = (state) => {
            const requestId = `${state}:${++getterSampleSequence}`;
            const page = readNativeStylesheetState();
            let isolated;
            const responseListener = (event) => {
                if (typeof event.detail !== "string") {
                    return;
                }

                try {
                    const response = JSON.parse(event.detail);
                    if (response.requestId === requestId) {
                        isolated = response.snapshot;
                    }
                } catch (error) {
                    isolated = {complete: false, error: describeGetterError(error)};
                }
            };
            document.addEventListener(getterSampleResponseEvent, responseListener);
            try {
                document.dispatchEvent(new CustomEvent(getterSampleEvent, {detail: requestId}));
            } catch (error) {
                isolated = {complete: false, error: describeGetterError(error)};
            } finally {
                document.removeEventListener(getterSampleResponseEvent, responseListener);
            }

            return {
                state,
                requestId,
                synchronous: isolated !== undefined,
                page,
                isolated: isolated ?? {complete: false, error: "no-synchronous-isolated-response"},
            };
        };
        const initialBridgeReplace = CSSStyleSheet.prototype.replace;
        const initialBridgeActive = initialBridgeReplace !== nativeReplaceBaseline &&
            CSSStyleDeclaration.prototype.setProperty !== nativeSetProperty;
        const adoptedSheet = new CSSStyleSheet();
        adoptedSheet.replaceSync("#actual-target { color: #212c37; }");
        document.adoptedStyleSheets = [adoptedSheet];
        const retainedList = document.adoptedStyleSheets;
        const retainedBeforeDisable = retainedList.includes(adoptedSheet);
        const baselineColor = getComputedStyle(target).color;
        const nativeGetterSamples = [sampleNativeGetters("renderer-disabled")];
        const effect = globalThis.WebsiteRenderer.createAppliedEffect({
            document,
            renderer,
            enableArguments: [{immediateModify: true}],
            isCurrent: () => true,
        });
        const ownedStyles = () => [...document.querySelectorAll("style")].filter((node) =>
            renderer.outputOwnership.isOwnedNode(node));
    const generatedRules = () => [
        ...ownedStyles().flatMap((style) => [...(style.sheet?.cssRules ?? [])]),
        ...[...document.adoptedStyleSheets]
            .filter((sheet) => sheet !== adoptedSheet)
            .flatMap((sheet) => [...(sheet.cssRules ?? [])]),
    ].map((rule) => rule.cssText).join("\n");
        const generatedTargetRules = () => [
            ...[...document.styleSheets]
                .filter((sheet) => sheet !== websiteSheet)
                .flatMap((sheet) => [...(sheet.cssRules ?? [])]),
            ...[...document.adoptedStyleSheets]
                .filter((sheet) => sheet !== adoptedSheet)
                .flatMap((sheet) => [...(sheet.cssRules ?? [])]),
        ]
            .filter((rule) => rule.cssText.includes("#actual-target"))
            .map((rule) => rule.cssText)
            .join("\n");
        const transformedColor = getComputedStyle(target).color;
        nativeGetterSamples.push(sampleNativeGetters("renderer-active"));
        let suspendedColor;
        let suspendedOwnedStyles;
        effect.withOutputSuspended(() => {
            suspendedColor = getComputedStyle(target).color;
            suspendedOwnedStyles = ownedStyles().length;
            nativeGetterSamples.push(sampleNativeGetters("output-suspended"));
        });
        const resumedColor = getComputedStyle(target).color;
        const suspensionWorked = transformedColor !== baselineColor &&
            suspendedColor === baselineColor && resumedColor === transformedColor &&
            suspendedOwnedStyles === 0 && ownedStyles().length > 0;
        const nativeGetterSamplingSynchronous = nativeGetterSamples.length === 3 &&
            nativeGetterSamples.every((sample) => sample.synchronous);
        const websiteSheetPreserved = document.getElementById("actual-website-style") === websiteStyle &&
            websiteStyle.sheet === websiteSheet &&
            JSON.stringify([...websiteSheet.cssRules].map((rule) => rule.cssText)) === JSON.stringify(websiteRules);

        let replacementEventCount = 0;
        let replacementEventAddressMatches = false;
        document.addEventListener("website-renderer-stylesheet-replaced", (event) => {
            replacementEventCount++;
            const address = event.detail?.address;
            replacementEventAddressMatches ||= address?.root === "document" && address.adoptedIndex === 0;
        });
        let inlineHintCount = 0;
        target.addEventListener("website-renderer-inline-style-change", () => inlineHintCount++);
        const retiredPendingReplacement = adoptedSheet.replace(nativeDescriptors.pendingReplacementMarker);
        effect.dispose();
        const retainedWhileDisabled = retainedList.includes(adoptedSheet);
        const nativeMethodsRestored = CSSStyleSheet.prototype.replace === nativeReplaceBaseline &&
            CSSStyleDeclaration.prototype.setProperty === nativeSetProperty;
        document.dispatchEvent(new Event("website-renderer-inline-style-start"));
        const forgedStartIgnored = CSSStyleSheet.prototype.replace === nativeReplaceBaseline &&
            CSSStyleDeclaration.prototype.setProperty === nativeSetProperty;
        const hintsBeforeRetiredWrite = inlineHintCount;
        target.style.setProperty("--website-renderer-retired-control", "1");
        const retiredInlineListenerInert = inlineHintCount === hintsBeforeRetiredWrite;
        report({
            stage: "bridge-retired",
            ok: initialBridgeActive && nativeMethodsRestored && forgedStartIgnored &&
                retiredInlineListenerInert && replacementEventCount === 0,
            initialBridgeActive,
            nativeMethodsRestored,
            forgedStartIgnored,
            retiredInlineListenerInert,
            retainedWhileDisabled,
        });

        globalThis.continueRendererNativeControl = () => {
            (async () => {
                const reactivatedBridgeReplace = CSSStyleSheet.prototype.replace;
                const freshBridgeInstalled = reactivatedBridgeReplace !== nativeReplaceBaseline &&
                    reactivatedBridgeReplace !== initialBridgeReplace &&
                    CSSStyleDeclaration.prototype.setProperty !== nativeSetProperty;
                const secondEffect = globalThis.WebsiteRenderer.createAppliedEffect({
                    document,
                    renderer,
                    enableArguments: [{immediateModify: true}],
                    isCurrent: () => true,
                });
                nativeDescriptors.releasePendingReplacement();
                const retiredReplacementResult = await retiredPendingReplacement;
                const pendingRetiredReplacementInert = retiredReplacementResult === adoptedSheet &&
                    replacementEventCount === 0;
                const reactivatedList = document.adoptedStyleSheets;
                const retainedAfterReactivation = retainedList.includes(adoptedSheet);
                const adoptedListStable = retainedBeforeDisable && retainedWhileDisabled &&
                    retainedAfterReactivation && reactivatedList.includes(adoptedSheet);
                const adoptedStyleSheetArray = Array.isArray(reactivatedList);
                const adoptedRendererSheetCount = reactivatedList.filter((sheet) => sheet !== adoptedSheet).length;
                const rendererMode = document.documentElement.getAttribute("data-darkreader-mode");
                const replacementHookInstalled = CSSStyleSheet.prototype.replace !== nativeReplaceBaseline;
        const rendererRefreshAvailable = typeof renderer.refreshStylesheets === "function";
        const inlineOutputBeforeReplacement = target.style.getPropertyValue("--darkreader-inline-color");
        const generatedOutputBeforeReplacement = generatedRules();
        const generatedTargetBeforeReplacement = generatedTargetRules();
        const replacedSheet = await adoptedSheet.replace("#actual-target { color: #dce6f0; }");
        const inlineOutputAfterReplacement = target.style.getPropertyValue("--darkreader-inline-color");
        const generatedOutputAfterReplacement = generatedRules();
        const generatedTargetAfterReplacement = generatedTargetRules();
        const asynchronousReplacementWorked = replacedSheet === adoptedSheet &&
            rendererRefreshAvailable && replacementHookInstalled && replacementEventCount === 1 &&
            replacementEventAddressMatches &&
            generatedTargetBeforeReplacement.includes("var(--darkreader-text-212c37") &&
            generatedTargetAfterReplacement.includes("var(--darkreader-text-dce6f0") &&
            !generatedTargetAfterReplacement.includes("var(--darkreader-text-212c37");

        const nativeError = await nativeReplace.call(websiteSheet, "#actual-target { color: rgb(1, 2, 3); }")
            .then(() => null, (error) => ({name: error.name, message: error.message}));
        let returned;
        const reportedRejection = new Promise((resolve) => {
            const finish = (event) => {
                if (event.promise !== returned) {
                    return;
                }
                event.preventDefault();
                globalThis.removeEventListener("unhandledrejection", finish);
                resolve({name: event.reason?.name, message: event.reason?.message});
            };
            globalThis.addEventListener("unhandledrejection", finish);
            globalThis.setTimeout(() => {
                globalThis.removeEventListener("unhandledrejection", finish);
                resolve(null);
            }, 500);
        });
        returned = websiteSheet.replace("#actual-target { color: rgb(1, 2, 3); }");
        const reportedError = await reportedRejection;
        const unhandledReplacementReporting = returned instanceof Promise &&
            reportedError !== null && nativeError !== null &&
            reportedError.name === nativeError.name && reportedError.message === nativeError.message;

                const lifecycleWorked = pendingRetiredReplacementInert && freshBridgeInstalled &&
                    nativeMethodsRestored && forgedStartIgnored && retiredInlineListenerInert;
                secondEffect.dispose();
                delete globalThis.continueRendererNativeControl;
                report({
            ok: lifecycleWorked && suspensionWorked && websiteSheetPreserved && adoptedListStable &&
                asynchronousReplacementWorked && unhandledReplacementReporting &&
                nativeGetterSamplingSynchronous,
            lifecycleWorked,
            initialBridgeActive,
            nativeMethodsRestored,
            forgedStartIgnored,
            retiredInlineListenerInert,
            pendingRetiredReplacementInert,
            freshBridgeInstalled,
            suspensionWorked,
            nativeGetterSamplingSynchronous,
            nativeGetterSamples,
            websiteSheetPreserved,
            adoptedListStable,
            adoptedStyleSheetArray,
            adoptedRendererSheetCount,
            rendererMode,
            asynchronousReplacementWorked,
            rendererRefreshAvailable,
            replacementHookInstalled,
            replacementEventCount,
            replacementEventAddressMatches,
            unhandledReplacementReporting,
            inlineOutputBeforeReplacement,
            inlineOutputAfterReplacement,
            generatedOutputBeforeHasOld: generatedOutputBeforeReplacement.includes("212c37"),
            generatedOutputAfterHasOld: generatedOutputAfterReplacement.includes("212c37"),
            generatedOutputAfterHasNew: generatedOutputAfterReplacement.includes("dce6f0"),
            generatedOutputChanged: generatedOutputBeforeReplacement !== generatedOutputAfterReplacement,
            generatedTargetBeforeHasOld: generatedTargetBeforeReplacement.includes("212c37"),
            generatedTargetAfterHasOld: generatedTargetAfterReplacement.includes("212c37"),
            generatedTargetAfterHasNew: generatedTargetAfterReplacement.includes("dce6f0"),
            baselineColor,
            transformedColor,
            suspendedColor,
            resumedColor,
            nativeError,
            reportedError,
                });
            })().catch((error) => report({
                ok: false,
                error: String(error),
                stack: error?.stack ?? null,
            }));
        };
        })().catch((error) => report({
            ok: false,
            error: String(error),
            stack: error?.stack ?? null,
        }));
    };
})();
