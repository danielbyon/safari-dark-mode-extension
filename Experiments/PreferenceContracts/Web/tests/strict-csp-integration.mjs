import { DocumentReceiver } from "../src/receiver.ts";
import { NativeAppearanceMonitor } from "../src/native-appearance-monitor.ts";
import "../../../../WebsiteRenderer/src/applied-effect.mjs";
import "../../../../WebsiteRenderer/src/inline-style-lease.mjs";

const RESULT_HANDLER = "strictCSPResult";

function send(type, fields = {}) {
    globalThis.webkit.messageHandlers[RESULT_HANDLER].postMessage({ type, ...fields });
}

function websiteState(document) {
    const siteSheet = document.getElementById("site-css")?.sheet;
    const adopted = Array.from(document.adoptedStyleSheets ?? []);
    return {
        siteSheetPresent: Boolean(siteSheet),
        siteSheetEnabled: siteSheet ? !siteSheet.disabled : false,
        siteRules: siteSheet ? Array.from(siteSheet.cssRules, (rule) => rule.cssText) : [],
        adoptedSheetCount: adopted.length,
        adoptedRules: adopted.flatMap((sheet) => Array.from(sheet.cssRules, (rule) => rule.cssText)),
        pageAdoptedSample: document.documentElement?.getAttribute("data-strict-csp-page-sample") ?? "",
        pageScriptBlocked: document.body?.dataset.inlinePageRan !== "true",
        csp: document.querySelector('meta[http-equiv="Content-Security-Policy"]')?.content ?? "",
    };
}

function isWebsiteAdoptedSheet(sheet) {
    return Array.from(sheet.cssRules ?? []).some((rule) =>
        rule.cssText.includes(".adopted-target") && rule.cssText.includes("rgb(10, 20, 30)"),
    );
}

function makeDecision(recipient, revision, generation, useMyTheme) {
    return {
        recipient,
        revision,
        generation,
        topDocument: "strict-csp-document",
        topLevelURL: document.URL,
        navigation: 1,
        policy: { active: true, useMyTheme, preview: false },
    };
}

export async function start() {
    try {
        const api = globalThis.DarkReader;
        if (!api?.outputOwnership || typeof api.refreshStylesheets !== "function") {
            throw new Error("The generated WebsiteRenderer artifact is unavailable");
        }
        const { createAppliedEffect, createInlineStyleLease } = globalThis.WebsiteRenderer ?? {};
        if (typeof createAppliedEffect !== "function" || typeof createInlineStyleLease !== "function") {
            throw new Error("The maintained WebsiteRenderer effect modules are unavailable");
        }

        const outputOwnership = api.outputOwnership;
        const initialAdoptedSheetCount = Array.from(document.adoptedStyleSheets ?? []).length;
        const refreshListeners = new Set();
        let activeEffect;
        let refreshSequence = 0;
        let initialCSS = "";
        let ordinaryCSSUpdated = false;
        let adoptedListCSSUpdated = false;
        let adoptedRuleCSSUpdated = false;
        let adoptedLengthRemovalUpdated = false;
        let previousAdoptedRendererColor = "";
        let authority = {
            grant: "granted",
            paused: false,
            access: { status: "valid", evidence: { validity: { kind: "nonExpiring" } } },
            nativeAppearance: "light",
            topDocument: "strict-csp-document",
            topLevelURL: document.URL,
            navigation: 1,
        };

        const activeAppearance = new NativeAppearanceMonitor(document, {
            outputOwnership,
            withOutputSuspended: (readWebsite) => activeEffect?.withOutputSuspended(readWebsite) ?? readWebsite(),
        });
        const recipient = {
            profile: "strict-csp",
            privateBrowsing: false,
            tab: 1,
            frame: 0,
            document: "strict-csp-document",
            connection: "strict-csp-connection",
        };
        let activeAuthorized = true;
        let activeApplications = 0;
        let preservedApplications = 0;
        let activeReceiver;
        const renderer = {
            enable(...args) {
                return Reflect.apply(api.enable, api, args);
            },
            disable() {
                return Reflect.apply(api.disable, api, []);
            },
            refreshStylesheets(sheets = []) {
                const selected = Array.from(sheets ?? []);
                Reflect.apply(api.refreshStylesheets, api, [selected]);
                queueMicrotask(async () => {
                    try {
                        const css = await api.exportGeneratedCSS();
                        const activeSample = activeAppearance.current();
                        const adoptedTarget = document.querySelector(".adopted-target");
                        const adoptedWebsiteColor = adoptedTarget
                            ? activeEffect?.withOutputSuspended(() => document.defaultView.getComputedStyle(adoptedTarget).color) ?? "unknown"
                            : "missing";
                        const adoptedRendererColor = adoptedTarget ? document.defaultView.getComputedStyle(adoptedTarget).color : "missing";
                        const change = {
                            sequence: ++refreshSequence,
                            sheetCount: selected.length,
                            selectedSiteSheet: selected.includes(document.getElementById("site-css")?.sheet),
                            selectedAdoptedSheet: selected.some(isWebsiteAdoptedSheet),
                            css,
                            activeSample,
                            adoptedWebsiteColor,
                            adoptedRendererColor,
                            rendererEnabled: api.isEnabled(),
                            activeApplications,
                            site: websiteState(document),
                        };
                        if (change.sequence === 1) ordinaryCSSUpdated = css !== initialCSS;
                        if (change.sequence === 2) {
                            adoptedListCSSUpdated = change.site.adoptedSheetCount > initialAdoptedSheetCount;
                            previousAdoptedRendererColor = adoptedRendererColor;
                        }
                        if (change.sequence === 3) {
                            adoptedRuleCSSUpdated = change.selectedAdoptedSheet &&
                                adoptedRendererColor !== adoptedWebsiteColor &&
                                adoptedRendererColor !== previousAdoptedRendererColor;
                        }
                        if (change.sequence === 6) {
                            const rules = change.site.adoptedRules;
                            const hasTargetOutput = rules.some((rule) =>
                                rule.includes(".adopted-target") && rule.includes("var(--darkreader-"));
                            const hasExtraOutput = rules.some((rule) =>
                                rule.includes(".adopted-extra") && rule.includes("var(--darkreader-"));
                            adoptedLengthRemovalUpdated = hasTargetOutput && !hasExtraOutput;
                        }
                        for (const listener of refreshListeners) listener(change);
                    } catch (error) {
                        send("error", { error: String(error) });
                    }
                });
            },
            outputOwnership,
        };

        function makeActiveEffect() {
            activeApplications++;
            const isCurrent = () => activeAuthorized && authority.grant === "granted";
            const inlineStyles = createInlineStyleLease({ document, isCurrent, outputOwnership });
            const effect = createAppliedEffect({
                document,
                renderer,
                enableArguments: [{ immediateModify: true }],
                isCurrent,
                inlineStyles,
            });
            activeEffect = effect;
            return {
                refresh: (sheets) => effect.refresh(sheets),
                dispose() {
                    effect.dispose();
                    if (activeEffect === effect) activeEffect = undefined;
                },
            };
        }

        activeReceiver = new DocumentReceiver(
            recipient,
            () => authority,
            () => Date.now(),
            makeActiveEffect,
            undefined,
            { appearance: activeAppearance, rendererConfiguration: () => renderer },
        );

        refreshListeners.add((change) => {
            send("refresh", {
                sequence: change.sequence,
                sheetCount: change.sheetCount,
                selectedSiteSheet: change.selectedSiteSheet,
                selectedAdoptedSheet: change.selectedAdoptedSheet,
                generatedCSS: change.css,
                activeAppearance: change.activeSample,
                adoptedWebsiteColor: change.adoptedWebsiteColor,
                adoptedRendererColor: change.adoptedRendererColor,
                activeRendererEnabled: change.rendererEnabled,
                activeApplications: change.activeApplications,
                site: change.site,
            });
            if (change.sequence !== 6) return;

            activeAuthorized = false;
            activeReceiver.disconnect();
            const rendererDisabledAfterDispose = !api.isEnabled();
            const preservedAppearanceSource = new NativeAppearanceMonitor(document, {
                outputOwnership,
                withOutputSuspended: (readWebsite) => readWebsite(),
            });
            const preservedAppearance = preservedAppearanceSource.current();
            authority = { ...authority, nativeAppearance: preservedAppearance };
            const preservedReceiver = new DocumentReceiver(
                recipient,
                () => authority,
                () => Date.now(),
                () => {
                    preservedApplications++;
                    return { dispose() {}, refresh() {} };
                },
                undefined,
                { appearance: preservedAppearanceSource, rendererConfiguration: () => renderer },
            );
            const preservedDecisionAccepted = preservedReceiver.deliver(makeDecision(recipient, 2, 2, false));
            const finalAppearance = preservedAppearanceSource.current();
            const site = websiteState(document);
            const retainedAdoptedSheet = site.adoptedRules.some((rule) => rule.includes(".adopted-target"));
            send("complete", {
                initialAppearance: "light",
                activeAppearance: change.activeSample,
                activeRendererEnabled: change.rendererEnabled,
                activeApplications,
                ordinaryCSSUpdated,
                adoptedListCSSUpdated,
                adoptedRuleCSSUpdated,
                adoptedLengthRemovalUpdated,
                rendererDisabledAfterDispose,
                preservedDecisionAccepted,
                preservedAppearance: finalAppearance,
                preservedApplications,
                siteSheetPresent: site.siteSheetPresent,
                siteSheetEnabled: site.siteSheetEnabled,
                siteRules: site.siteRules,
                retainedAdoptedSheet,
                adoptedRules: site.adoptedRules,
                pageScriptBlocked: site.pageScriptBlocked,
            });
            preservedReceiver.disconnect();
        });

        if (!activeReceiver.deliver(makeDecision(recipient, 1, 1, true))) {
            throw new Error("The authorized active receiver rejected its initial decision");
        }
        if (!api.isEnabled() || !document.getElementById("site-css")?.sheet) {
            throw new Error("The active renderer or strict-CSP site stylesheet did not initialize");
        }
        const initialAppearance = activeAppearance.current();
        initialCSS = await api.exportGeneratedCSS();
        send("ready", {
            initialAppearance,
            initialCSS,
            activeRendererEnabled: api.isEnabled(),
            activeApplications,
            site: websiteState(document),
        });
    } catch (error) {
        send("error", { error: String(error) });
    }
}
