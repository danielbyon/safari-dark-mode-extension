const CHANGE_EVENT = "website-renderer-inline-style-change";
const START_EVENT = "website-renderer-inline-style-start";
const STOP_EVENT = "website-renderer-inline-style-stop";

function dispatch(document, type) {
    const EventConstructor = document.defaultView?.Event;
    if (EventConstructor) {
        document.dispatchEvent(new EventConstructor(type));
    }
}

function isElement(value) {
    return value !== null && typeof value === "object" && value.nodeType === 1 && value.style;
}

/**
 * Tracks page-authored inline declaration changes for one renderer lifetime.
 * The main-world bridge sends synchronous, composed notifications after
 * successful CSSOM calls. The lease keeps owner references weak and restores
 * the latest declarations after renderer cleanup, including owners later
 * detached from the document. When the document provides `AbortController`,
 * one abort signal removes document and owner listeners together. A manual
 * removal path handles documents without it. `outputOwnership.ownsStyleProperty`
 * supplies the ownership check for each declaration the renderer may restore.
 *
 * @param {{document: Document, isCurrent?: () => boolean,
 *   outputOwnership?: {ownsStyleProperty?: (element: HTMLElement, name: string) => boolean}}} options
 */
function createInlineStyleLease({document, isCurrent = () => true, outputOwnership}) {
    if (!document?.addEventListener || typeof WeakRef !== "function") {
        throw new TypeError("An active document and WeakRef support are required");
    }

    const recordsByElement = new WeakMap();
    const records = new Set();
    const ownersWithListener = new WeakSet();
    const handledEvents = new WeakSet();
    const AbortControllerConstructor = document.defaultView?.AbortController;
    const listenerController = typeof AbortControllerConstructor === "function"
        ? new AbortControllerConstructor()
        : null;
    const changeListenerOptions = listenerController
        ? {capture: true, signal: listenerController.signal}
        : true;
    let state = "active";

    function recordFor(element) {
        let record = recordsByElement.get(element);
        if (!record) {
                record = {
                    owner: new WeakRef(element),
                    declarations: new Map(),
                    styleAttributePresent: element.hasAttribute("style"),
                };
            recordsByElement.set(element, record);
            records.add(record);
        }
        if (!ownersWithListener.has(element)) {
            ownersWithListener.add(element);
            element.addEventListener(CHANGE_EVENT, onChange, changeListenerOptions);
        }
        return record;
    }

    function ownsStyleProperty(element, propertyName) {
        return outputOwnership?.ownsStyleProperty?.(element, propertyName) === true;
    }

    function saveProperty(element, record, propertyName) {
        try {
            const value = element.style.getPropertyValue(propertyName);
            const priority = element.style.getPropertyPriority(propertyName);
            record.declarations.set(propertyName, {
                value: value === "" ? null : value,
                priority: value === "" ? "" : priority,
            });
        } catch {
            // Detached or unusual declarations can fail; other owners stay tracked.
        }
    }

    function saveAffected(element, record) {
        const style = element.style;
        const affected = new Set(record.declarations.keys());
        for (let index = 0; index < style.length; index++) {
            const propertyName = style.item(index);
            if (ownsStyleProperty(element, propertyName)) {
                affected.add(propertyName);
            }
        }
        for (const propertyName of affected) {
            saveProperty(element, record, propertyName);
        }
    }

    function onChange(event) {
        const owner = event.composedPath?.()[0] ?? event.target;
        if (handledEvents.has(event) || state !== "active" || !isCurrent() || !isElement(owner)) {
            return;
        }
        handledEvents.add(event);
        const propertyName = event.detail?.propertyName;
        if (typeof propertyName === "string" && propertyName.length > 0) {
            const existing = recordsByElement.get(owner);
            if (!ownsStyleProperty(owner, propertyName) && !existing?.declarations.has(propertyName)) {
                return;
            }
            const record = recordFor(owner);
            record.styleAttributePresent = owner.hasAttribute("style");
            saveProperty(owner, record, propertyName);
        } else if (propertyName === null) {
            const existing = recordsByElement.get(owner);
            const hasOwnedDeclaration = Array.from({length: owner.style.length}, (_, index) => owner.style.item(index))
                .some((name) => ownsStyleProperty(owner, name));
            if (!hasOwnedDeclaration && !existing?.declarations.size) {
                return;
            }
            const record = recordFor(owner);
            record.styleAttributePresent = owner.hasAttribute("style");
            saveAffected(owner, record);
        }
    }

    document.addEventListener(CHANGE_EVENT, onChange, changeListenerOptions);
    dispatch(document, START_EVENT);

    return {
        restoreLatest() {
            let failure;
            for (const record of records) {
                const element = record.owner.deref();
                if (!element) {
                    records.delete(record);
                    continue;
                }
                for (const [propertyName, saved] of record.declarations) {
                    try {
                    const value = element.style.getPropertyValue(propertyName);
                    const priority = element.style.getPropertyPriority(propertyName);
                    if (value !== (saved.value ?? "") || priority !== saved.priority) {
                        if (saved.value === null) {
                            element.style.removeProperty(propertyName);
                        } else {
                            element.style.setProperty(propertyName, saved.value, saved.priority);
                        }
                        }
                    } catch (error) {
                        failure ??= error;
                    }
                }
            if (!record.styleAttributePresent && element.style.length === 0 && element.hasAttribute("style")) {
                try {
                    element.removeAttribute("style");
                } catch (error) {
                    failure ??= error;
                }
            }
            }
            if (failure) {
                throw failure;
            }
        },
        dispose() {
            if (state !== "active") {
                return;
            }
            state = "disposed";
            const failures = [];
            const attempt = (operation) => {
                try {
                    operation();
                } catch (error) {
                    failures.push(error);
                }
            };
            if (listenerController) {
                attempt(() => listenerController.abort());
            } else {
                attempt(() => document.removeEventListener(CHANGE_EVENT, onChange, true));
                for (const record of records) {
                    attempt(() => record.owner.deref()?.removeEventListener(CHANGE_EVENT, onChange, true));
                }
            }
            try {
                dispatch(document, STOP_EVENT);
            } catch (error) {
                failures.push(error);
                try {
                    dispatch(document, STOP_EVENT);
                } catch (retryError) {
                    failures.push(retryError);
                }
            }
            records.clear();
            if (failures.length > 0) {
                throw failures[0];
            }
        },
    };
}

globalThis.WebsiteRenderer ??= {};
globalThis.WebsiteRenderer.createInlineStyleLease = createInlineStyleLease;
