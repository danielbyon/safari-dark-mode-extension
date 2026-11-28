const port = browser.runtime.connect({name: "probe-editor"});
function control<T extends HTMLElement>(id: string) {
    const node = document.getElementById(id);
    if (!node) throw new Error(`Missing marker control: ${id}`);
    return node as T;
}
const status = control("status");
const calibration = control("calibration");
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
    }
});
port.onDisconnect.addListener(() => {
    status.textContent = "Background disconnected. Reopen the popup.";
    document.querySelectorAll("fieldset").forEach(controls => { controls.disabled = true; });
});
send("refresh");
export {};
