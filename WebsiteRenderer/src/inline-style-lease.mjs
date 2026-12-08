const CHANGE_EVENT = "website-renderer-inline-style-change";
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
 * The MAIN-world bridge sends synchronous, composed notifications with style
 * text before and after each supported write. The effect checks connected
 * owners against `MutationRecord`s. The lease reads current DOM values and
 * priorities for restoration. Same-value and detached writes have no record
 * and can be forged. V1 accepts preservation of an existing renderer-owned
 * declaration; events grant no render authority or resource access and cannot
 * revive a retired effect.
 * Restoration writes are ignored as feedback. The lease keeps owner references
 * weak and restores the latest declarations after renderer cleanup. When the
 * document provides `AbortController`, one signal removes listeners together.
 * A manual removal path handles documents without it. `outputOwnership`
 * identifies the declarations the renderer may restore.
 * The extension-controlled MAIN-world bridge must already be installed; lease
 * creation and disposal cannot install or reactivate a bridge instance.
 *
 * @param {{document: Document, isCurrent?: () => boolean,
 *   outputOwnership?: {ownsStyleProperty?: (element: HTMLElement, name: string) => boolean},
 *   isAuthoredChange?: (event: Event) => boolean}} options
 */
function createInlineStyleLease({document, isCurrent = () => true, outputOwnership, isAuthoredChange}) {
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
    let restorationDepth = 0;
    const styleActions = new Set(["property", "removeProperty", "setProperty", "setAttribute", "removeAttribute", "toggleAttribute"]);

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

    function saveAffected(element, record, additionalPropertyNames = []) {
        const style = element.style;
        const affected = new Set(record.declarations.keys());
        for (const propertyName of additionalPropertyNames) {
            if (ownsStyleProperty(element, propertyName)) {
                affected.add(propertyName);
            }
        }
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
        if (handledEvents.has(event) || state !== "active" || restorationDepth > 0 ||
            !isCurrent() || !isElement(owner)) {
            return;
        }
        const detail = event.detail;
        if (!detail || !styleActions.has(detail.action) ||
            (detail.beforeStyle !== null && typeof detail.beforeStyle !== "string") ||
            (detail.afterStyle !== null && typeof detail.afterStyle !== "string")) {
            return;
        }
        try {
            if (owner.getAttribute("style") !== detail.afterStyle) {
                return;
            }
        } catch {
            return;
        }
        if (typeof isAuthoredChange === "function" && isAuthoredChange(event) !== true && owner.isConnected) {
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
            // The event snapshot identifies candidate names; saved values come from the live element.
            const previousStyle = document.createElement("span").style;
            previousStyle.cssText = detail.beforeStyle ?? "";
            const previouslyOwnedProperties = Array.from({length: previousStyle.length}, (_, index) => previousStyle.item(index))
                .filter((name) => ownsStyleProperty(owner, name));
            const hasOwnedDeclaration = Array.from({length: owner.style.length}, (_, index) => owner.style.item(index))
                .some((name) => ownsStyleProperty(owner, name));
            if (!hasOwnedDeclaration && !existing?.declarations.size && previouslyOwnedProperties.length === 0) {
                return;
            }
            const record = recordFor(owner);
            record.styleAttributePresent = owner.hasAttribute("style");
            saveAffected(owner, record, previouslyOwnedProperties);
        }
    }

    document.addEventListener(CHANGE_EVENT, onChange, changeListenerOptions);
    return {
        restoreLatest() {
            const failures = [];
            restorationDepth++;
            try {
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
                            failures.push(error);
                        }
                    }
                    if (!record.styleAttributePresent && element.style.length === 0 && element.hasAttribute("style")) {
                        try {
                            element.removeAttribute("style");
                        } catch (error) {
                            failures.push(error);
                        }
                    }
                }
            } finally {
                restorationDepth--;
            }
            if (failures.length > 0) {
                throw failures[0];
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
