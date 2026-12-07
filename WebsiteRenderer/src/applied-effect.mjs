const OUTPUT_SUSPEND_EVENT = "website-renderer-output-suspend";
const OUTPUT_RESUME_EVENT = "website-renderer-output-resume";

function emit(document, type) {
    const EventConstructor = document.defaultView?.Event;
    if (EventConstructor) {
        document.dispatchEvent(new EventConstructor(type));
    }
}

function isRendererNode(node) {
    return node?.nodeType === 1 && (node.matches?.(".darkreader") || node.closest?.(".darkreader"));
}

function changedStyleProperties(document, target, previousText) {
    const previous = document.createElement("span").style;
    previous.cssText = previousText ?? "";
    const current = target.style;
    const names = new Set();
    for (let index = 0; index < previous.length; index++) names.add(previous.item(index));
    for (let index = 0; index < current.length; index++) names.add(current.item(index));
    return [...names].filter((name) => previous.getPropertyValue(name) !== current.getPropertyValue(name) ||
        previous.getPropertyPriority(name) !== current.getPropertyPriority(name));
}

function isRendererOutputMutation(document, record) {
    if (isRendererNode(record.target)) {
        return true;
    }
    if (record.type === "attributes") {
        if (record.attributeName?.startsWith("data-darkreader-")) {
            return true;
        }
        if (record.attributeName === "style" && record.target?.nodeType === 1) {
            const changed = changedStyleProperties(document, record.target, record.oldValue);
            return changed.length === 0 || changed.every((name) => name.startsWith("--darkreader-"));
        }
    }
    if (record.type === "childList") {
        const changed = [...record.addedNodes, ...record.removedNodes];
        return changed.length > 0 && changed.every(isRendererNode);
    }
    return record.type === "characterData" && isRendererNode(record.target.parentElement);
}

function observeOptions() {
    return {attributes: true, attributeOldValue: true, childList: true, characterData: true, subtree: true};
}

/**
 * Owns one renderer effect and its observation lifetime. The owner must call
 * `dispose()` when policy revision or generation, document or receiver
 * identity, preview identity, finite access deadlines, or renderer config
 * changes. `isCurrent` guards work when callbacks run; it does not subscribe
 * to those changes. A matching `render` decision alone does not keep an old
 * effect valid.
 *
 * @param {{document: Document, renderer: {enable: (...args: unknown[]) => unknown, disable: () => unknown},
 *   enableArguments?: unknown[], isCurrent: () => boolean, onMutation?: (records: MutationRecord[]) => void,
 *   inlineStyles?: ReturnType<typeof createInlineStyleLease>}} options
 */
function createAppliedEffect({
    document,
    renderer,
    enableArguments = [],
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
        inlineStyles?.dispose();
        return {refresh: () => false, dispose() {}};
    }

    const activeInlineStyles = inlineStyles ??
        globalThis.WebsiteRenderer.createInlineStyleLease({document, isCurrent});
    if (!isCurrent()) {
        activeInlineStyles.dispose();
        return {refresh: () => false, dispose() {}};
    }

    const MutationObserverConstructor = document.defaultView.MutationObserver;
    let state = "active";
    let generation = 0;
    let suspensionDepth = 0;
    let refreshQueued = false;
    const observer = MutationObserverConstructor ? new MutationObserverConstructor((records) => {
        if (state !== "active") {
            return;
        }
        if (!isCurrent()) {
            dispose();
            return;
        }
        const websiteRecords = records.filter((record) => !isRendererOutputMutation(document, record));
        if (websiteRecords.length > 0) {
            onMutation?.(websiteRecords);
        }
    }) : null;
    observer?.observe(document, observeOptions());

    function queueRefresh() {
        if (refreshQueued || state !== "active") {
            return;
        }
        refreshQueued = true;
        const scheduledGeneration = generation;
        queueMicrotask(() => {
            refreshQueued = false;
            if (state === "active" && generation === scheduledGeneration) {
                refresh();
            }
        });
    }

    function runWithOutputSuspended(operation) {
        const entryGeneration = generation;
        const outermost = suspensionDepth === 0;
        let result = false;
        const failures = [];
        suspensionDepth++;
        try {
            if (outermost) {
                emit(document, OUTPUT_SUSPEND_EVENT);
            }
            if (state !== "active" || generation !== entryGeneration) {
                result = false;
            } else if (!isCurrent()) {
                dispose();
            } else {
                result = operation();
            }
        } catch (error) {
            failures.push(error);
        }
        try {
            observer?.takeRecords();
        } catch (error) {
            failures.push(error);
        }
        suspensionDepth--;
        if (state === "active" && generation === entryGeneration) {
            try {
                if (!isCurrent()) {
                    dispose();
                }
            } catch (error) {
                failures.push(error);
            }
            if (state === "active" && generation === entryGeneration && outermost && suspensionDepth === 0) {
                try {
                    emit(document, OUTPUT_RESUME_EVENT);
                } catch (error) {
                    failures.push(error);
                }
                if (refreshQueued) {
                    refreshQueued = false;
                    queueRefresh();
                }
            }
        }
        if (failures.length > 0) {
            throw failures[0];
        }
        return result;
    }

    function refresh() {
        if (state !== "active") {
            return false;
        }
        if (!isCurrent()) {
            dispose();
            return false;
        }
        if (suspensionDepth > 0) {
            refreshQueued = true;
            return false;
        }
        runWithOutputSuspended(() => renderer.enable(...enableArguments));
        return state === "active";
    }

    function dispose() {
        if (state !== "active") {
            return;
        }
        state = "disposing";
        generation++;
        refreshQueued = false;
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
            attempt(() => emit(document, OUTPUT_SUSPEND_EVENT));
        }
        attempt(() => observer?.disconnect());
        attempt(() => renderer.disable());
        attempt(() => activeInlineStyles.restoreLatest());
        attempt(() => activeInlineStyles.dispose());
        state = "disposed";
        if (outermost) {
            suspensionDepth--;
        }
        if (failures.length > 0) {
            throw failures[0];
        }
    }

    try {
        runWithOutputSuspended(() => renderer.enable(...enableArguments));
    } catch (error) {
        try {
            dispose();
        } catch {
            // Keep the original startup failure after attempting full cleanup.
        }
        throw error;
    }

    return {refresh, dispose};
}

globalThis.WebsiteRenderer ??= {};
globalThis.WebsiteRenderer.createAppliedEffect = createAppliedEffect;
