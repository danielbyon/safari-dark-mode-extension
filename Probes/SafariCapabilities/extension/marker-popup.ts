const port = browser.runtime.connect({name: "probe-editor"});
function control<T extends HTMLElement>(id: string) {
    const node = document.getElementById(id);
    if (!node) throw new Error(`Missing marker control: ${id}`);
    return node as T;
}
const status = control("status");
const calibration = control("calibration");
const diagnostics = control<HTMLElement>("diagnostics");
const pause = control<HTMLInputElement>("pause");
const role = control<HTMLSelectElement>("role");
const send = (action: string, value?: unknown) => port.postMessage({type: "action", action, value});

for (const expected of ["allow", "deny", "ask"]) {
    control(expected).onclick = () => send("calibrate", {role: role.value, expected});
}
control("tab-on").onclick = () => send("override", "on");
control("tab-restore").onclick = () => send("override", "restore");
pause.onchange = () => send("pause", pause.checked);
function record(value: unknown): value is Record<string, unknown> {
    return typeof value === "object" && value !== null;
}

function alias(value: unknown, pattern: RegExp) {
    return typeof value === "string" && pattern.test(value) ? value : "unknown";
}

function decisionLabel(value: unknown) {
    if (!record(value) || !Number.isSafeInteger(value.revision) || !Number.isSafeInteger(value.inputRevision) ||
        typeof value.enabled !== "boolean") return "pending";
    return `r${value.revision}/i${value.inputRevision} ${value.enabled ? "enabled" : "disabled"}`;
}

function color(value: unknown) {
    return typeof value === "string" && /^rgba?\([0-9., %/]+\)$/.test(value) ? value : "unknown";
}

function formatDiagnostics(value: unknown) {
    if (!record(value) || !Array.isArray(value.documents)) return "Waiting for worker diagnostics";
    const popup = record(value.popupBinding) ? value.popupBinding : {};
    const lines = [
        `Worker: ${alias(value.workerAlias, /^W-[a-f0-9]{8}$/)}`,
        `Popup: ${alias(popup.tabAlias, /^T-[a-f0-9]{8}-[1-9][0-9]*$/)} / ${alias(popup.topDocumentAlias, /^D-[a-f0-9]{8}-[1-9][0-9]*$/)} ` +
            `(${popup.registered === true ? "registered" : "unregistered"})`,
    ];
    for (const item of value.documents) {
        if (!record(item)) continue;
        const local = record(item.localReport) ? item.localReport : {};
        const marker = record(item.marker) ? item.marker : {};
        const frame = item.frame === "top" || item.frame === "child" ? item.frame : "unknown";
        const nativeDark = ["light", "dark", "unknown"].includes(String(local.nativeDark)) ? local.nativeDark : "unknown";
        const systemDark = typeof local.systemDark === "boolean" ? String(local.systemDark) : "unknown";
        const inputRevision = Number.isSafeInteger(local.inputRevision) ? local.inputRevision : "unknown";
        const occurrences = Number.isSafeInteger(marker.occurrences) && Number(marker.occurrences) >= 0
            ? marker.occurrences : "unknown";
        lines.push(`${alias(item.tabAlias, /^T-[a-f0-9]{8}-[1-9][0-9]*$/)}/${alias(item.documentAlias, /^D-[a-f0-9]{8}-[1-9][0-9]*$/)} ${frame}; ` +
            `connection ${alias(item.connectionAlias, /^C-[a-f0-9]{8}-[1-9][0-9]*$/)}; ` +
            `registration ${item.registered === true ? alias(item.registrationAlias, /^R-[a-f0-9]{8}-[1-9][0-9]*$/) : "pending"}; ` +
            `last published ${decisionLabel(item.publishedDecision)}; last accepted ${decisionLabel(item.acceptedDecision)}; ` +
            `last local input ${inputRevision}, native ${nativeDark}, system dark ${systemDark}; last marker instances ${occurrences}; ` +
            `last computed ${color(marker.foreground)} / ${color(marker.background)}`);
    }
    return lines.join("\n");
}

port.onMessage.addListener(message => {
    if (!record(message)) return;
    if (message.type === "error" && typeof message.reason === "string") {
        status.textContent = message.reason;
    } else if (message.type === "state" && typeof message.paused === "boolean") {
        pause.checked = message.paused;
        pause.disabled = false;
        const decision = message.decision;
        status.textContent = record(decision) && typeof decision.reason === "string" ? decision.reason : "Waiting for a fixture document";
        const last = Array.isArray(message.calibration) ? message.calibration.at(-1) : undefined;
        calibration.textContent = record(last)
            ? `${last.role} · expected ${last.expected} · observed ${last.observed} · qualified ${last.qualified}`
            : "Awaiting calibration";
        if (record(message.grants)) {
            control("grants").textContent = `127.0.0.1: ${message.grants.top} · localhost: ${message.grants.frame}`;
        }
        diagnostics.textContent = formatDiagnostics(message.diagnostics);
    }
});
port.onDisconnect.addListener(() => {
    status.textContent = "Background disconnected. Reopen the popup.";
    document.querySelectorAll("fieldset").forEach(controls => { controls.disabled = true; });
});
send("refresh");
export {};
