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
        const nativeReplace = CSSStyleSheet.prototype.replace;
        const adoptedSheet = new CSSStyleSheet();
        adoptedSheet.replaceSync("#adopted-target { color: rgb(33, 44, 55); }");
        document.adoptedStyleSheets = [adoptedSheet];
        const retainedList = document.adoptedStyleSheets;
        const retainedBeforeDisable = retainedList.includes(adoptedSheet);
        const baselineColor = getComputedStyle(target).color;
        const effect = globalThis.WebsiteRenderer.createAppliedEffect({
            document,
            renderer,
            isCurrent: () => true,
        });
        const ownedStyles = () => [...document.querySelectorAll("style")].filter((node) =>
            renderer.outputOwnership.isOwnedNode(node));
        const transformedColor = getComputedStyle(target).color;
        let suspendedColor;
        let suspendedOwnedStyles;
        effect.withOutputSuspended(() => {
            suspendedColor = getComputedStyle(target).color;
            suspendedOwnedStyles = ownedStyles().length;
        });
        const resumedColor = getComputedStyle(target).color;
        const suspensionWorked = transformedColor !== baselineColor &&
            suspendedColor === baselineColor && resumedColor === transformedColor &&
            suspendedOwnedStyles === 0 && ownedStyles().length > 0;
        const websiteSheetPreserved = document.getElementById("actual-website-style") === websiteStyle &&
            websiteStyle.sheet === websiteSheet &&
            JSON.stringify([...websiteSheet.cssRules].map((rule) => rule.cssText)) === JSON.stringify(websiteRules);

        effect.dispose();
        const retainedWhileDisabled = retainedList.includes(adoptedSheet);
        const secondEffect = globalThis.WebsiteRenderer.createAppliedEffect({
            document,
            renderer,
            isCurrent: () => true,
        });
        const reactivatedList = document.adoptedStyleSheets;
        const retainedAfterReactivation = retainedList.includes(adoptedSheet);
        const adoptedListStable = retainedBeforeDisable && retainedWhileDisabled &&
            retainedAfterReactivation && reactivatedList.includes(adoptedSheet);

        const replacedSheet = await adoptedSheet.replace("#adopted-target { color: rgb(220, 230, 240); }");
        const asynchronousReplacementWorked = replacedSheet === adoptedSheet &&
            [...adoptedSheet.cssRules].some((rule) => rule.cssText.includes("220, 230, 240"));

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

        secondEffect.dispose();
        report({
            ok: suspensionWorked && websiteSheetPreserved && adoptedListStable &&
                asynchronousReplacementWorked && unhandledReplacementReporting,
            suspensionWorked,
            websiteSheetPreserved,
            adoptedListStable,
            asynchronousReplacementWorked,
            unhandledReplacementReporting,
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
})();
