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
 * The main-world bridge sends synchronous hints after native CSSOM calls; this
 * lease stores only weak references to elements and restores the latest values
 * after the renderer removes its own output.
 *
 * @param {{document: Document, isCurrent?: () => boolean}} options
 */
function createInlineStyleLease({document, isCurrent = () => true}) {
    if (!document?.addEventListener || typeof WeakRef !== "function") {
        throw new TypeError("An active document and WeakRef support are required");
    }

    const recordsByElement = new WeakMap();
    const records = new Set();
    const ownersWithListener = new WeakSet();
    const handledEvents = new WeakSet();
    let state = "active";

    function recordFor(element) {
        let record = recordsByElement.get(element);
        if (!record) {
            record = {owner: new WeakRef(element), declarations: new Map()};
            recordsByElement.set(element, record);
            records.add(record);
        }
        if (!ownersWithListener.has(element)) {
            ownersWithListener.add(element);
            element.addEventListener(CHANGE_EVENT, onChange, true);
        }
        return record;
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

    function saveAll(element, record) {
        const style = element.style;
        const current = new Set();
        for (let index = 0; index < style.length; index++) {
            const propertyName = style.item(index);
            current.add(propertyName);
            saveProperty(element, record, propertyName);
        }
        for (const propertyName of record.declarations.keys()) {
            if (!current.has(propertyName)) {
                record.declarations.set(propertyName, {value: null, priority: ""});
            }
        }
    }

    function onChange(event) {
        if (handledEvents.has(event) || state !== "active" || !isCurrent() || !isElement(event.target)) {
            return;
        }
        handledEvents.add(event);
        const record = recordFor(event.target);
        const propertyName = event.detail?.propertyName;
        if (typeof propertyName === "string" && propertyName.length > 0) {
            saveProperty(event.target, record, propertyName);
        } else if (propertyName === null) {
            saveAll(event.target, record);
        }
    }

    document.addEventListener(CHANGE_EVENT, onChange, true);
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
                        if (saved.value === null) {
                            element.style.removeProperty(propertyName);
                        } else {
                            element.style.setProperty(propertyName, saved.value, saved.priority);
                        }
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
            document.removeEventListener(CHANGE_EVENT, onChange, true);
            for (const record of records) {
                record.owner.deref()?.removeEventListener(CHANGE_EVENT, onChange, true);
            }
            dispatch(document, STOP_EVENT);
            records.clear();
        },
    };
}

globalThis.WebsiteRenderer ??= {};
globalThis.WebsiteRenderer.createInlineStyleLease = createInlineStyleLease;
