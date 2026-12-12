interface Response {
    worker: string;
    reply: {
        version: number;
        revision?: number;
        error?: string;
        operationID?: string;
        fields?: Record<string, unknown>;
    };
}
type Send = (message: unknown) => Promise<Response>;
declare const browser: { runtime: { sendMessage: Send } };

const appearanceFields = [
    "mode", "background", "text", "link", "brightness", "contrast", "saturation", "warmth", "imageDimming",
] as const;
type AppearanceField = (typeof appearanceFields)[number];
type Control = HTMLInputElement | HTMLSelectElement;

const sliderRanges: Partial<Record<AppearanceField, readonly [number, number]>> = {
    brightness: [0, 200],
    contrast: [0, 200],
    saturation: [0, 200],
    warmth: [0, 100],
    imageDimming: [0, 100],
};

function element<T extends HTMLElement>(root: Document, selector: string): T {
    const value = root.querySelector<T>(selector);
    if (!value) throw new Error(`Missing control ${selector}`);
    return value;
}

function pickerColor(value: unknown): string | undefined {
    if (typeof value !== "string") return undefined;
    if (/^#[\da-f]{6}$/i.test(value)) return value.toLowerCase();
    if (/^#[\da-f]{3}$/i.test(value)) {
        return `#${value.slice(1).split("").map((digit) => digit + digit).join("")}`.toLowerCase();
    }
    return undefined;
}

/** The popup edits global appearance values through the version-one native bridge. */
export function mountPopup(root: Document, send: Send): Promise<void> {
    const controls = new Map<AppearanceField, Control>();
    for (const field of appearanceFields) {
        controls.set(field, element<Control>(root, `#${field}`));
    }
    const read = element<HTMLButtonElement>(root, "#read");
    const write = element<HTMLButtonElement>(root, "#write");
    const output = element<HTMLElement>(root, "#result");
    const savedDisplay = new Map<AppearanceField, string | number>();
    const dirty = new Set<AppearanceField>();
    let revision: number | undefined;
    // A failed write may have reached the store, so keep its draft until a fresh read.
    let recoveryDraft: Map<AppearanceField, string | number> | undefined;
    let busy = false;

    function readValue(field: AppearanceField): string | number {
        const control = controls.get(field);
        if (!control) throw new Error(`Missing control #${field}`);
        return sliderRanges[field] ? Number(control.value) : control.value;
    }

    function refreshWriteState(): void {
        write.disabled = busy || revision === undefined || dirty.size === 0;
    }

    function updateDirty(field: AppearanceField): void {
        const value = readValue(field);
        if (Object.is(value, savedDisplay.get(field))) dirty.delete(field);
        else dirty.add(field);
        if (recoveryDraft && (recoveryDraft.has(field) || dirty.has(field))) {
            recoveryDraft.set(field, value);
        }
        const range = sliderRanges[field];
        if (range) {
            const input = controls.get(field) as HTMLInputElement;
            const value = Number(input.value);
            const valueOutput = root.querySelector<HTMLOutputElement>(`#${field}-value`);
            if (valueOutput) valueOutput.value = `${value}%`;
            input.setAttribute("aria-valuetext", `${value} percent`);
        }
        refreshWriteState();
    }

    function loadFields(fields: Record<string, unknown> | undefined): {unshown: string[]; outOfRange: string[]} {
        const unshown: string[] = [];
        const outOfRange: string[] = [];
        for (const field of appearanceFields) {
            const control = controls.get(field);
            if (!control) continue;
            const saved = fields?.[field];
            const range = sliderRanges[field];
            if (saved === undefined) {
                savedDisplay.set(field, readValue(field));
                continue;
            }
            if (field === "mode") {
                if (saved === "adaptive" || saved === "palette") control.value = saved;
                else unshown.push("mode");
            } else if (field === "background" || field === "text" || field === "link") {
                const color = pickerColor(saved);
                if (color) control.value = color;
                else unshown.push(field);
            } else if (range) {
                if (typeof saved !== "number" || !Number.isFinite(saved)) {
                    unshown.push(field);
                } else {
                    const [minimum, maximum] = range;
                    const shown = Math.min(maximum, Math.max(minimum, saved));
                    control.value = String(shown);
                    const valueOutput = root.querySelector<HTMLOutputElement>(`#${field}-value`);
                    if (valueOutput) {
                        valueOutput.value = saved === shown ? `${saved}%` : `Saved ${saved}%; slider shows ${shown}%`;
                    }
                    (control as HTMLInputElement).setAttribute("aria-valuetext", `${saved} percent saved`);
                    if (saved !== shown) outOfRange.push(field);
                }
            }
            savedDisplay.set(field, range && typeof saved === "number" && Number.isFinite(saved)
                ? saved
                : readValue(field));
        }
        dirty.clear();
        return {unshown, outOfRange};
    }

    function restoreDraft(
        fields: Record<string, unknown> | undefined,
        unshown: string[],
        savedBeforeRead: Map<AppearanceField, string | number>,
        draft: Map<AppearanceField, string | number>,
    ): void {
        for (const [field, value] of draft) {
            const control = controls.get(field);
            if (!control) continue;
            const unrepresented = fields?.[field] === undefined || unshown.includes(field);
            if (unrepresented) {
                const saved = savedBeforeRead.get(field);
                if (saved !== undefined) savedDisplay.set(field, saved);
            }
            control.value = String(value);
            updateDirty(field);
            if (unrepresented) dirty.add(field);
        }
        refreshWriteState();
    }

    async function request(operationID?: string): Promise<void> {
        if (busy) return;
        const isWrite = operationID !== undefined;
        const edits = Object.fromEntries([...dirty].map((field) => [field, readValue(field)]));
        const message = isWrite
            ? {
                  version: 1,
                  operationID,
                  baseRevision: revision,
                  action: "edit",
                  target: {scope: {kind: "global"}, expected: "global"},
                  edits,
              }
            : {version: 1, action: "read"};

        busy = true;
        read.disabled = true;
        refreshWriteState();
        output.textContent = isWrite ? "Saving global appearance…" : "Reading saved global appearance…";
        try {
            const response = await send(message);
            const reply = response.reply;
            if (
                reply.version !== 1 ||
                !Number.isSafeInteger(reply.revision) ||
                reply.error ||
                (isWrite && reply.operationID !== operationID)
            ) throw new Error(reply.error ?? "Unverified reply");

            revision = reply.revision;
            if (isWrite) {
                for (const field of Object.keys(edits) as AppearanceField[]) {
                    const sentValue = edits[field];
                    savedDisplay.set(field, sentValue);
                    if (Object.is(readValue(field), sentValue)) dirty.delete(field);
                    else dirty.add(field);
                }
                const savedStatus = Object.keys(edits).length === 1 && Object.hasOwn(edits, "background")
                    ? "Global background saved."
                    : "Global appearance saved.";
                output.textContent = dirty.size > 0 ? `${savedStatus} Newer edits are not saved.` : savedStatus;
            } else {
                const preserveDraft = recoveryDraft !== undefined || dirty.size > 0;
                const draft = new Map<AppearanceField, string | number>(recoveryDraft ?? []);
                for (const field of dirty) draft.set(field, readValue(field));
                const savedBeforeRead = preserveDraft ? new Map(savedDisplay) : undefined;
                const {unshown, outOfRange} = loadFields(reply.fields);
                if (preserveDraft && savedBeforeRead) {
                    restoreDraft(reply.fields, unshown, savedBeforeRead, draft);
                    recoveryDraft = undefined;
                }
                const onlyBackground = reply.fields && Object.keys(reply.fields).length === 1 && Object.hasOwn(reply.fields, "background");
                const notices = [];
                if (preserveDraft && dirty.size > 0) notices.push("Unsaved edits were kept.");
                if (unshown.length > 0) {
                    notices.push(`Some saved values cannot be shown by these controls: ${unshown.join(", ")}.`);
                }
                if (outOfRange.length > 0) {
                    notices.push(`Out-of-range values are preserved; when effective, rendering uses the selected theme or built-in fallback: ${outOfRange.join(", ")}.`);
                }
                if (notices.length > 0) {
                    output.textContent = notices.join(" ");
                } else if (onlyBackground) {
                    output.textContent = "Loaded saved global background.";
                } else {
                    output.textContent = "Loaded saved global appearance.";
                }
            }
        } catch (error) {
            revision = undefined;
            if (isWrite) {
                const recoveryFields = new Set<AppearanceField>([
                    ...(Object.keys(edits) as AppearanceField[]),
                    ...dirty,
                ]);
                recoveryDraft = new Map(
                    [...recoveryFields].map((field) => [field, readValue(field)]),
                );
            }
            const detail = error instanceof Error ? error.message : String(error);
            output.textContent = `Could not ${isWrite ? "save" : "read"} global appearance: ${detail}`;
        } finally {
            busy = false;
            read.disabled = false;
            refreshWriteState();
        }
    }

    for (const field of appearanceFields) {
        const control = controls.get(field);
        if (!control) continue;
        savedDisplay.set(field, readValue(field));
        control.oninput = () => updateDirty(field);
        control.onchange = () => updateDirty(field);
    }
    read.onclick = () => request();
    write.onclick = () => request(globalThis.crypto.randomUUID());
    return request();
}

if (typeof browser !== "undefined")
    void mountPopup(document, (message) => browser.runtime.sendMessage(message));
