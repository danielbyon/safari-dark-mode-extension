const OUTPUT_SUSPEND_EVENT = "website-renderer-output-suspend";
const OUTPUT_RESUME_EVENT = "website-renderer-output-resume";
const OUTPUT_WRITE_START_EVENT = "website-renderer-output-write-start";
const OUTPUT_WRITE_STOP_EVENT = "website-renderer-output-write-stop";
const INLINE_STYLE_CHANGE_EVENT = "website-renderer-inline-style-change";
const INLINE_STYLE_STOP_EVENT = "website-renderer-inline-style-stop";
const STYLESHEET_REPLACED_EVENT = "website-renderer-stylesheet-replaced";

function emit(document, type) {
    const EventConstructor = document.defaultView?.Event;
    if (EventConstructor) {
        document.dispatchEvent(new EventConstructor(type));
    }
}

function runRendererOperation(document, operation, beforeOutputWriteStop) {
    let result;
    let failed = false;
    let failure;
    try {
        emit(document, OUTPUT_WRITE_START_EVENT);
    } catch (error) {
        failed = true;
        failure = error;
    }
    try {
        if (!failed) {
            result = operation();
        }
    } catch (error) {
        if (!failed) {
            failed = true;
            failure = error;
        }
    }
    try {
        beforeOutputWriteStop?.();
    } catch (error) {
        if (!failed) {
            failed = true;
            failure = error;
        }
    }
    try {
        emit(document, OUTPUT_WRITE_STOP_EVENT);
    } catch (error) {
        if (!failed) {
            failed = true;
            failure = error;
        }
    }
    if (failed) {
        throw failure;
    }
    return result;
}

function changedStyleProperties(document, previousText, currentText) {
    const previous = document.createElement("span").style;
    previous.cssText = previousText ?? "";
    const current = document.createElement("span").style;
    current.cssText = currentText ?? "";
    const names = new Set();
    for (let index = 0; index < previous.length; index++) names.add(previous.item(index));
    for (let index = 0; index < current.length; index++) names.add(current.item(index));
    return [...names].filter((name) => previous.getPropertyValue(name) !== current.getPropertyValue(name) ||
        previous.getPropertyPriority(name) !== current.getPropertyPriority(name));
}

function isRendererOutputMutation(document, record, ownership, currentStyleText) {
    if (ownership?.isOwnedNode?.(record.target)) {
        return true;
    }
    if (record.type === "attributes") {
        if (record.attributeName === "style" && record.target?.nodeType === 1) {
            const changed = changedStyleProperties(document, record.oldValue, currentStyleText);
            return changed.length > 0 && changed.every((name) => ownership?.ownsStyleProperty?.(record.target, name));
        }
        return ownership?.ownsAttribute?.(record.target, record.attributeName) === true;
    }
    if (record.type === "childList") {
        const changed = [...record.addedNodes, ...record.removedNodes];
        return changed.length > 0 && changed.every((node) => ownership?.isOwnedNode?.(node) === true);
    }
    return record.type === "characterData" && ownership?.isOwnedNode?.(record.target) === true;
}

function observeOptions() {
    return {attributes: true, attributeOldValue: true, childList: true, characterData: true, subtree: true};
}

function readWebsiteSynchronously(readWebsite) {
    const result = readWebsite();
    if (result !== null && (typeof result === "object" || typeof result === "function") &&
        typeof result.then === "function") {
        throw new TypeError("The website read must be synchronous");
    }
    return result;
}

/**
 * Owns one renderer effect and its observation lifetime. The caller keeps the
 * effect only while policy revision and generation, document and receiver,
 * preview identity, access deadline, and renderer config remain current.
 * `isCurrent` checks authority when work runs; the caller disposes the effect
 * when any listed lifetime value changes. `withOutputSuspended` disables
 * renderer output, restores the latest authored values and priorities for
 * affected inline properties, reads website appearance synchronously, and
 * resumes only while authority and generation remain current. Renderer records
 * are filtered by node and property identity.
 * Website records created during renderer writes are queued until each write
 * completes, while pending and read-time website mutations remain observable.
 * Composed main-world style notifications also preserve website edits to
 * inline properties that the renderer currently owns.
 * The MAIN-world bridge stop event disposes the effect before event dispatch returns.
 * Remote resource hooks are installed before rendering starts and remain bound to
 * this effect. Resource invalidation disables output before clearing loader data.
 * `refresh` sends selected stylesheets to the renderer's incremental refresh
 * API. An empty selection refreshes all sheets.
 *
 * @param {{document: Document, renderer: {
 *   enable: (...args: unknown[]) => unknown, disable: () => unknown,
 *   refreshStylesheets?: (sheets: CSSStyleSheet[]) => unknown,
 *   outputOwnership?: {isOwnedNode?: (node: Node) => boolean, ownsAttribute?: (node: Element, name: string) => boolean,
 *     ownsStyleProperty?: (node: HTMLElement, name: string) => boolean, clear?: () => void}},
 *   enableArguments?: unknown[], resourceLoader?: {authorize: (request: object) => boolean | Promise<boolean>,
 *     fetch: (request: object) => Promise<string | undefined>, invalidate: (origin: string) => void,
 *     dispose: () => void}, isCurrent: () => boolean, onMutation?: (records: MutationRecord[]) => void,
 *   inlineStyles?: ReturnType<typeof createInlineStyleLease>}} options
 * @returns {{refresh: (sheets?: Iterable<CSSStyleSheet>) => boolean,
 *   withOutputSuspended: <T>(readWebsite: () => T) => T | false,
 *   invalidateResource: (address: string) => boolean, dispose: () => void}}
 */
function createAppliedEffect({
    document,
    renderer,
    enableArguments = [],
    resourceLoader,
    isCurrent,
    onMutation,
    inlineStyles,
}) {
    if (typeof isCurrent !== "function") {
        throw new TypeError("An authority predicate is required");
    }
    if (!document?.defaultView || typeof renderer?.enable !== "function" || typeof renderer?.disable !== "function") {
        throw new TypeError("A browser document and renderer are required");
    }
    if (!isCurrent()) {
        let cleanupError;
        let cleanupFailed = false;
        try {
            inlineStyles?.dispose();
        } catch (error) {
            cleanupError = error;
            cleanupFailed = true;
        }
        try {
            resourceLoader?.dispose?.();
        } catch (error) {
            if (!cleanupFailed) cleanupError = error;
            cleanupFailed = true;
        }
        if (cleanupFailed) throw cleanupError;
        return {refresh: () => false, invalidateResource: () => false, dispose() {}};
    }
    if (resourceLoader && (typeof resourceLoader.authorize !== "function" ||
        typeof resourceLoader.fetch !== "function" || typeof resourceLoader.invalidate !== "function" ||
        typeof resourceLoader.dispose !== "function")) {
        throw new TypeError("A complete receiver-scoped resource loader is required");
    }

    let activeInlineStyles;
    const MutationObserverConstructor = document.defaultView.MutationObserver;
    let state = "active";
    let generation = 0;
    let resourceTransition = false;
    let resourceHooks;
    let suspensionDepth = 0;
    let notifyingOutputSuspended = false;
    let acceptingDisposalInlineWrites = false;
    let rendererOperationDepth = 0;
    let refreshQueued = false;
    let refreshAllQueued = false;
    let queuedSheets = new Set();
    let refreshFlushScheduled = false;
    function websiteMutationRecords(records, authoredStyleRecords = new Set()) {
        const latestStyleByTarget = new Map();
        const websiteRecords = [];
        for (let index = records.length - 1; index >= 0; index--) {
            const record = records[index];
            let currentStyleText;
            if (record.type === "attributes" && record.attributeName === "style") {
                currentStyleText = latestStyleByTarget.has(record.target)
                    ? latestStyleByTarget.get(record.target)
                    : record.target.getAttribute("style");
                latestStyleByTarget.set(record.target, record.oldValue);
            }
            if (authoredStyleRecords.has(record) ||
                !isRendererOutputMutation(document, record, renderer.outputOwnership, currentStyleText)) {
                websiteRecords.push(record);
            }
        }
        return websiteRecords.reverse();
    }

    function deliverWebsiteMutationRecords(records) {
        if (state !== "active") {
            return;
        }
        if (!isCurrent()) {
            dispose();
            return;
        }
        if (records.length > 0) {
            onMutation?.(records);
        }
    }

    function deliverMutationRecords(records) {
        deliverWebsiteMutationRecords(websiteMutationRecords(records));
    }

    let queuedWebsiteMutationRecords = [];
    let websiteMutationDeliveryScheduled = false;
    function queueWebsiteMutationDelivery(records) {
        if (records.length === 0) {
            return;
        }
        queuedWebsiteMutationRecords.push(...records);
        if (websiteMutationDeliveryScheduled) {
            return;
        }
        websiteMutationDeliveryScheduled = true;
        document.defaultView.queueMicrotask(() => {
            websiteMutationDeliveryScheduled = false;
            const pending = queuedWebsiteMutationRecords;
            queuedWebsiteMutationRecords = [];
            deliverWebsiteMutationRecords(pending);
        });
    }

    const observer = MutationObserverConstructor
        ? new MutationObserverConstructor(deliverMutationRecords)
        : null;
    observer?.observe(document, observeOptions());

    function deliverPendingMutations() {
        const records = observer?.takeRecords() ?? [];
        if (records.length > 0) {
            deliverMutationRecords(records);
        }
    }

    const acceptedAuthoredEvents = new WeakSet();
    const styleActions = new Set(["property", "removeProperty", "setProperty", "setAttribute", "removeAttribute", "toggleAttribute"]);

    function forwardAuthoredStyleMutation(event) {
        if (state !== "active" && !acceptingDisposalInlineWrites) {
            return;
        }
        const owner = event.composedPath?.()[0] ?? event.target;
        const detail = event.detail;
        if (owner?.nodeType !== 1 || !detail || !styleActions.has(detail.action) ||
            (detail.beforeStyle !== null && typeof detail.beforeStyle !== "string") ||
            (detail.afterStyle !== null && typeof detail.afterStyle !== "string")) {
            return;
        }
        let currentStyleText;
        try {
            currentStyleText = owner.getAttribute("style");
        } catch {
            return;
        }
        if (currentStyleText !== detail.afterStyle) {
            return;
        }
        const records = observer?.takeRecords() ?? [];
        let afterStyle = currentStyleText;
        let authoredRecord = null;
        for (let index = records.length - 1; index >= 0; index--) {
            const record = records[index];
            if (record.type === "attributes" && record.attributeName === "style" && record.target === owner) {
                if (record.oldValue === detail.beforeStyle && afterStyle === detail.afterStyle) {
                    authoredRecord = record;
                    break;
                }
                afterStyle = record.oldValue;
            }
        }
        const accepted = authoredRecord !== null ||
            (detail.beforeStyle === detail.afterStyle && rendererOperationDepth === 0);
        if (accepted) {
            acceptedAuthoredEvents.add(event);
        }
        const authoredStyleRecords = authoredRecord ? new Set([authoredRecord]) : new Set();
        queueWebsiteMutationDelivery(websiteMutationRecords(records, authoredStyleRecords));
    }

    document.addEventListener(INLINE_STYLE_CHANGE_EVENT, forwardAuthoredStyleMutation, true);
    document.addEventListener(STYLESHEET_REPLACED_EVENT, onStylesheetReplaced, true);

    try {
        activeInlineStyles = inlineStyles ?? globalThis.WebsiteRenderer.createInlineStyleLease({
            document,
            isCurrent: () => acceptingDisposalInlineWrites || isCurrent(),
            outputOwnership: renderer.outputOwnership,
            isAuthoredChange: (event) => acceptedAuthoredEvents.has(event),
        });
    } catch (error) {
        const attemptCleanup = (operation) => {
            try {
                operation();
            } catch {
                // The setup error remains the failure reported to the caller.
            }
        };
        attemptCleanup(() => observer?.disconnect());
        attemptCleanup(() => document.removeEventListener(INLINE_STYLE_CHANGE_EVENT, forwardAuthoredStyleMutation, true));
        attemptCleanup(() => document.removeEventListener(STYLESHEET_REPLACED_EVENT, onStylesheetReplaced, true));
        attemptCleanup(() => resourceLoader?.dispose());
        throw error;
    }
    if (!isCurrent()) {
        const failures = [];
        const attempt = (operation) => {
            try {
                operation();
            } catch (error) {
                failures.push(error);
            }
        };
        attempt(() => activeInlineStyles.dispose());
        attempt(() => observer?.disconnect());
        attempt(() => document.removeEventListener(INLINE_STYLE_CHANGE_EVENT, forwardAuthoredStyleMutation, true));
        attempt(() => document.removeEventListener(STYLESHEET_REPLACED_EVENT, onStylesheetReplaced, true));
        attempt(() => resourceLoader?.dispose());
        if (failures.length > 0) throw failures[0];
        return {refresh: () => false, dispose() {}};
    }

    function runTrackedRendererOperation(operation) {
        let result;
        const failures = [];
        rendererOperationDepth++;
        try {
            try {
                result = runRendererOperation(document, operation, () => {
                    queueWebsiteMutationDelivery(websiteMutationRecords(observer?.takeRecords() ?? []));
                });
            } catch (error) {
                failures.push(error);
            }
            try {
                queueWebsiteMutationDelivery(websiteMutationRecords(observer?.takeRecords() ?? []));
            } catch (error) {
                failures.push(error);
            }
        } finally {
            rendererOperationDepth--;
        }
        if (failures.length > 0) {
            throw failures[0];
        }
        return result;
    }

    function runSuspensionRendererOperation(operation) {
        return runTrackedRendererOperation(operation);
    }

    function resourceCallIsCurrent() {
        if (state !== "active" || resourceTransition) return false;
        if (!isCurrent()) {
            dispose();
            return false;
        }
        return true;
    }

    function installResourceHooks() {
        if (!resourceLoader) return;
        const rendererDescriptor = Object.getOwnPropertyDescriptor(renderer, "Plugins");
        let plugins = renderer.Plugins;
        let createdPlugins = false;
        if (plugins == null) {
            plugins = {};
            Object.defineProperty(renderer, "Plugins", {
                configurable: true,
                enumerable: rendererDescriptor?.enumerable ?? true,
                writable: true,
                value: plugins,
            });
            createdPlugins = true;
        }
        if (typeof plugins !== "object" || plugins === null) {
            throw new TypeError("Dark Reader resource hooks are unavailable");
        }
        const fetchDescriptor = Object.getOwnPropertyDescriptor(plugins, "fetch");
        const authorizeDescriptor = Object.getOwnPropertyDescriptor(plugins, "authorize");
        const previousFetch = plugins.fetch;
        const previousAuthorize = plugins.authorize;
        const fetch = async (request) => {
            if (!resourceCallIsCurrent()) return undefined;
            const result = await resourceLoader.fetch(request);
            return resourceCallIsCurrent() && typeof result === "string" ? result : undefined;
        };
        const authorize = async (request) => {
            if (!resourceCallIsCurrent()) return false;
            const result = await resourceLoader.authorize(request);
            return resourceCallIsCurrent() && result === true;
        };
        try {
            Object.defineProperty(plugins, "fetch", {configurable: true, enumerable: true, writable: true, value: fetch});
            Object.defineProperty(plugins, "authorize", {configurable: true, enumerable: true, writable: true, value: authorize});
        } catch (error) {
            if (plugins.fetch === fetch) {
                if (fetchDescriptor) Object.defineProperty(plugins, "fetch", fetchDescriptor);
                else delete plugins.fetch;
            }
            if (plugins.authorize === authorize) {
                if (authorizeDescriptor) Object.defineProperty(plugins, "authorize", authorizeDescriptor);
                else delete plugins.authorize;
            }
            if (createdPlugins && renderer.Plugins === plugins) {
                if (rendererDescriptor) Object.defineProperty(renderer, "Plugins", rendererDescriptor);
                else delete renderer.Plugins;
            }
            throw error;
        }
        resourceHooks = () => {
            if (plugins.fetch === fetch) {
                if (fetchDescriptor) Object.defineProperty(plugins, "fetch", fetchDescriptor);
                else delete plugins.fetch;
            }
            if (plugins.authorize === authorize) {
                if (authorizeDescriptor) Object.defineProperty(plugins, "authorize", authorizeDescriptor);
                else delete plugins.authorize;
            }
            if (createdPlugins && renderer.Plugins === plugins &&
                plugins.fetch === previousFetch && plugins.authorize === previousAuthorize) {
                if (rendererDescriptor) Object.defineProperty(renderer, "Plugins", rendererDescriptor);
                else delete renderer.Plugins;
            }
            resourceHooks = undefined;
        };
    }

    function invalidateResource(address) {
        if (state !== "active" || !resourceLoader) return false;
        if (!resourceCallIsCurrent()) return false;
        let origin;
        try {
            const url = new URL(address);
            if ((url.protocol !== "http:" && url.protocol !== "https:") || url.username || url.password) return false;
            origin = url.origin;
        } catch {
            return false;
        }
        const entryGeneration = generation;
        resourceTransition = true;
        try {
            runTrackedRendererOperation(() => renderer.disable());
            if (state !== "active" || generation !== entryGeneration || !isCurrent()) {
                dispose();
                return false;
            }
            resourceLoader.invalidate(origin);
            if (state !== "active" || generation !== entryGeneration || !isCurrent()) {
                dispose();
                return false;
            }
            resourceTransition = false;
            runTrackedRendererOperation(() => renderer.enable(...enableArguments));
            return state === "active" && generation === entryGeneration;
        } catch (error) {
            dispose();
            throw error;
        } finally {
            if (state === "active") resourceTransition = false;
        }
    }

    function queueRefresh(sheets) {
        if (state !== "active") {
            return;
        }
        refreshQueued = true;
        const requested = Array.from(sheets ?? []);
        if (requested.length === 0) {
            refreshAllQueued = true;
            queuedSheets.clear();
        } else if (!refreshAllQueued) {
            requested.forEach((sheet) => queuedSheets.add(sheet));
        }
        if (refreshFlushScheduled) {
            return;
        }
        refreshFlushScheduled = true;
        const scheduledGeneration = generation;
        queueMicrotask(() => {
            refreshFlushScheduled = false;
            if (!refreshQueued) {
                return;
            }
            const selectedSheets = refreshAllQueued ? [] : [...queuedSheets];
            refreshQueued = false;
            refreshAllQueued = false;
            queuedSheets = new Set();
            if (state === "active" && generation === scheduledGeneration) {
                refresh(selectedSheets);
            }
        });
    }

    function withOutputSuspended(readWebsite) {
        if (typeof readWebsite !== "function") {
            throw new TypeError("A synchronous website read is required");
        }
        if (state !== "active") {
            return false;
        }
        if (suspensionDepth > 0) {
            if (!isCurrent()) {
                dispose();
                return false;
            }
            return readWebsiteSynchronously(readWebsite);
        }
        if (!isCurrent()) {
            dispose();
            return false;
        }
        deliverPendingMutations();
        if (state !== "active") {
            return false;
        }
        if (!isCurrent()) {
            dispose();
            return false;
        }

        const entryGeneration = generation;
        let result;
        let disableAttempted = false;
        let disableSucceeded = false;
        let authoredInlineStateRestored = false;
        let suspendNotificationAttempted = false;
        const failures = [];
        suspensionDepth++;

        if (state === "active" && generation === entryGeneration) {
            try {
                if (!isCurrent()) {
                    dispose();
                } else {
                    disableAttempted = true;
                    runSuspensionRendererOperation(() => renderer.disable());
                    disableSucceeded = true;
                }
            } catch (error) {
                failures.push(error);
            }
        }

        if (disableAttempted && state === "active" && generation === entryGeneration) {
            try {
                if (!isCurrent()) {
                    dispose();
                } else {
                    runSuspensionRendererOperation(() => activeInlineStyles.restoreLatest());
                    authoredInlineStateRestored = true;
                }
            } catch (error) {
                failures.push(error);
            }
        }

        if (disableSucceeded && authoredInlineStateRestored && state === "active" && generation === entryGeneration) {
            notifyingOutputSuspended = true;
            try {
                suspendNotificationAttempted = true;
                emit(document, OUTPUT_SUSPEND_EVENT);
            } catch (error) {
                failures.push(error);
            } finally {
                notifyingOutputSuspended = false;
                try {
                    deliverPendingMutations();
                } catch (error) {
                    failures.push(error);
                }
            }
        }

        if (disableSucceeded && authoredInlineStateRestored && state === "active" && generation === entryGeneration) {
            try {
                if (!isCurrent()) {
                    dispose();
                } else {
                    result = readWebsiteSynchronously(readWebsite);
                }
            } catch (error) {
                failures.push(error);
            } finally {
                try {
                    deliverPendingMutations();
                } catch (error) {
                    failures.push(error);
                }
            }
        }

        if (state === "active" && generation === entryGeneration) {
            try {
                if (!isCurrent()) {
                    dispose();
                } else if (disableAttempted) {
                    runSuspensionRendererOperation(() => renderer.enable(...enableArguments));
                }
            } catch (error) {
                failures.push(error);
                try {
                    dispose();
                } catch (cleanupError) {
                    failures.push(cleanupError);
                }
            }
        }

        if (suspendNotificationAttempted && state === "active" && generation === entryGeneration) {
            try {
                emit(document, OUTPUT_RESUME_EVENT);
            } catch (error) {
                failures.push(error);
            }
        }
        suspensionDepth--;
        if (refreshQueued && state === "active") {
            queueRefresh(queuedSheets);
        }
        if (failures.length > 0) {
            throw failures[0];
        }
        return result;
    }

    function refresh(sheets = []) {
        if (state !== "active") {
            return false;
        }
        if (!isCurrent()) {
            dispose();
            return false;
        }
        if (typeof renderer.refreshStylesheets !== "function") {
            throw new TypeError("The renderer does not expose incremental stylesheet refresh");
        }
        if (suspensionDepth > 0 || rendererOperationDepth > 0) {
            queueRefresh(sheets);
            return false;
        }
        runTrackedRendererOperation(() => renderer.refreshStylesheets(Array.from(sheets ?? [])));
        return state === "active";
    }

    function onStylesheetReplaced(event) {
        if (state !== "active") {
            return;
        }
        if (!isCurrent()) {
            dispose();
            return;
        }
        const sheet = event.detail?.sheet;
        if (!sheet) {
            return;
        }
        try {
            refresh([sheet]);
        } catch {
            // Renderer refresh failure must not reject the website's replace() promise.
        }
    }

    function onBridgeRetired() {
        if (state === "active") {
            dispose();
        }
    }

    function dispose() {
        if (state !== "active") {
            return;
        }
        state = "disposing";
        generation++;
        refreshQueued = false;
        refreshAllQueued = false;
        queuedSheets.clear();
        queuedWebsiteMutationRecords = [];
        const outermost = suspensionDepth === 0;
        if (outermost) {
            suspensionDepth++;
        }
        const failures = [];
        const attempt = (operation) => {
            try {
                operation();
            } catch (error) {
                failures.push(error);
            }
        };
        if (outermost) {
            acceptingDisposalInlineWrites = true;
            try {
                attempt(() => emit(document, OUTPUT_SUSPEND_EVENT));
            } finally {
                acceptingDisposalInlineWrites = false;
            }
        }
        attempt(() => observer?.disconnect());
        attempt(() => document.removeEventListener(INLINE_STYLE_CHANGE_EVENT, forwardAuthoredStyleMutation, true));
        attempt(() => document.removeEventListener(STYLESHEET_REPLACED_EVENT, onStylesheetReplaced, true));
        attempt(() => document.removeEventListener(INLINE_STYLE_STOP_EVENT, onBridgeRetired, true));
        if (!notifyingOutputSuspended) {
            attempt(() => runTrackedRendererOperation(() => renderer.disable()));
        }
        attempt(() => activeInlineStyles.restoreLatest());
        attempt(() => activeInlineStyles.dispose());
        attempt(() => renderer.outputOwnership?.clear?.());
        attempt(() => resourceHooks?.());
        attempt(() => resourceLoader?.dispose());
        state = "disposed";
        if (outermost) {
            suspensionDepth--;
        }
        if (failures.length > 0) {
            throw failures[0];
        }
    }

    document.addEventListener(INLINE_STYLE_STOP_EVENT, onBridgeRetired, true);
    try {
        installResourceHooks();
        runTrackedRendererOperation(() => renderer.enable(...enableArguments));
    } catch (error) {
        try {
            dispose();
        } catch {
            // Keep the original startup failure after attempting full cleanup.
        }
        throw error;
    }

    return {refresh, withOutputSuspended, invalidateResource, dispose};
}

globalThis.WebsiteRenderer ??= {};
globalThis.WebsiteRenderer.createAppliedEffect = createAppliedEffect;
