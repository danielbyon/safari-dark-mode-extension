import {render} from "preact";
import {useEffect, useRef, useState} from "preact/hooks";
import {
    createPopupClient, popupChannel, samePopupEditor, sameSaveCommand,
    type PopupBinding, type PopupClientPort, type PopupCommand, type PopupState, type SaveCommand,
} from "./popup-session.ts";

type ActivationMode = "on" | "off" | "follow-system" | "schedule";
type DraftEdits = {activation?:ActivationMode|null; brightness?:number|null};

interface PopupBrowser {
    runtime:{connect(options:{name:string}):PopupClientPort};
}

function connectPopup() {
    const browser = (globalThis as typeof globalThis & {browser?:PopupBrowser}).browser;
    try { return browser ? createPopupClient(browser.runtime.connect({name:popupChannel})) : undefined; }
    catch { return undefined; }
}

function scopeName(scope:Record<string,unknown>|null): string {
    if (!scope || typeof scope.kind !== "string") return "unknown source";
    if (scope.kind === "global") return "all websites";
    if (scope.kind === "device") return "device setting";
    if (scope.kind === "host" && typeof scope.host === "string") return scope.host;
    if (scope.kind === "domain" && typeof scope.host === "string") return `domain rule for ${scope.host}`;
    if ((scope.kind === "section" || scope.kind === "page") && typeof scope.host === "string" &&
        typeof scope.path === "string") return `${scope.kind} rule for ${scope.host}${scope.path}`;
    if (scope.kind === "theme" && typeof scope.themeID === "string") return `theme ${scope.themeID}`;
    return "unknown source";
}

function accessName(state:PopupState): string {
    if (state.access.status === "valid") return "Available";
    if (state.access.status === "inactive") return "Inactive";
    return "Unknown";
}

function responseText(action:PopupCommand["action"], status:string): string {
    if (status === "saved") return "Saved. The receipt matched every edited field.";
    if (status === "unverified") return "Save was not confirmed. The draft is still here.";
    if (status === "invalid") return "The request was rejected. The draft is still here.";
    if (status === "rejected") return "The change wasn’t saved. Review the current settings and save your draft again.";
    if (status === "unavailable") return action === "save"
        ? "Saving is unavailable. The draft is still here."
        : "The current tab or permission state could not be confirmed.";
    if (action === "temporary") return "Temporary choice stored for this tab and host. Page effect is unverified.";
    if (action === "restore") return "Temporary choice cleared. Page effect is unverified.";
    if (action === "preview") return "Preview sent to the current document. Page effect is unverified.";
    if (action === "discard") return "Draft preview cleared.";
    return "Current website status loaded.";
}

/** Renders page status and keeps each draft and pending save tied to one receiver. */
function Popup() {
    const client = useRef<ReturnType<typeof connectPopup>>(undefined);
    const mounted = useRef(true);
    const inFlight = useRef(false);
    const requestSequence = useRef(0);
    const pendingSave = useRef<{editor:PopupBinding;command:SaveCommand}|undefined>(undefined);
    const [state,setState] = useState<PopupState>();
    const currentState = useRef<PopupState>();
    const [editorConfirmed,setEditorConfirmed] = useState(false);
    const editorConfirmationGeneration = useRef(0);
    const [draft,setDraft] = useState<DraftEdits>({});
    const [busy,setBusy] = useState(false);
    const [savePending,setSavePending] = useState(false);
    const [message,setMessage] = useState("Loading the current website…");

    async function run(command:PopupCommand) {
        if (!client.current || client.current.isClosed) client.current = connectPopup();
        const activeClient = client.current;
        if (!activeClient) {
            editorConfirmationGeneration.current++;
            setEditorConfirmed(false);
            setMessage("The popup connection is unavailable.");
            return;
        }
        if (inFlight.current && command.action !== "save") return;
        inFlight.current = true;
        const sequence = ++requestSequence.current;
        const confirmationAtStart = editorConfirmationGeneration.current;
        setBusy(true);
        try {
            const response = await activeClient.request(command);
            if (!mounted.current) return;
            const staleVerifiedSave = sequence !== requestSequence.current &&
                command.action === "save" && response.status === "saved";
            const latestState = currentState.current;
            if (sequence !== requestSequence.current && command.action === "save" &&
                response.status === "rejected" && pendingSave.current &&
                samePopupEditor(pendingSave.current.editor,command.binding) &&
                sameSaveCommand(pendingSave.current.command,command.command)) {
                pendingSave.current = undefined;
                setSavePending(false);
                editorConfirmationGeneration.current++;
                setEditorConfirmed(false);
                setMessage(responseText(command.action,response.status));
                return;
            }
            const staleReceiptMatchesEditor = staleVerifiedSave && command.action === "save" && !!latestState &&
                samePopupEditor(latestState.binding,command.binding);
            const resolvesCurrentOperation = staleReceiptMatchesEditor && !!pendingSave.current &&
                samePopupEditor(pendingSave.current.editor,latestState.binding) &&
                pendingSave.current.command.operationID === command.command.operationID;
            if (resolvesCurrentOperation) {
                if (response.state && samePopupEditor(latestState.binding,response.state.binding) &&
                    response.state.revision !== null &&
                    (latestState.revision === null || response.state.revision >= latestState.revision)) {
                    currentState.current = response.state;
                    setState(response.state);
                } else if (response.receiptRevision === undefined || latestState.revision === null ||
                    latestState.revision <= response.receiptRevision) {
                    // An intervening read may still describe the state before the commit.
                    editorConfirmationGeneration.current++;
                    setEditorConfirmed(false);
                }
                pendingSave.current = undefined;
                setSavePending(false);
                setDraft({});
                setMessage("Save completed. The receipt matched every edited field.");
                return;
            }
            if (sequence !== requestSequence.current && !resolvesCurrentOperation) {
                if (staleVerifiedSave && latestState && !staleReceiptMatchesEditor)
                    setMessage("Save completed for the previous editor. The current editor and its draft are unchanged.");
                return;
            }
            const bindingChanged = !!state && !!response.state &&
                !samePopupEditor(state.binding,response.state.binding);
            const savedWithoutCurrentState = command.action === "save" && response.status === "saved" && !response.state;
            let olderSameEditorState = false;
            if (response.state) {
                const latest = currentState.current;
                olderSameEditorState = !!latest && samePopupEditor(latest.binding,response.state.binding) &&
                    latest.revision !== null &&
                    (response.state.revision === null || response.state.revision < latest.revision);
                if (!olderSameEditorState) {
                    currentState.current = response.state;
                    setState(response.state);
                    if (confirmationAtStart === editorConfirmationGeneration.current) setEditorConfirmed(true);
                } else if (response.status === "unavailable" || response.status === "unverified" || response.status === "rejected") {
                    // Keep the last revision, but require a fresh read after authority becomes unavailable.
                    editorConfirmationGeneration.current++;
                    setEditorConfirmed(false);
                }
            } else if (savedWithoutCurrentState) {
                currentState.current = undefined;
                setState(undefined);
                setEditorConfirmed(false);
            } else if (response.status === "unavailable" || response.status === "unverified" || response.status === "rejected") {
                editorConfirmationGeneration.current++;
                setEditorConfirmed(false);
            }
            if (bindingChanged) {
                pendingSave.current = undefined;
                setSavePending(false);
                setDraft({});
            }
            if (command.action === "save" && (response.status === "invalid" || response.status === "rejected")) {
                pendingSave.current = undefined;
                setSavePending(false);
            } else if (command.action === "save" && response.status === "saved") {
                pendingSave.current = undefined;
                setSavePending(false);
                setDraft({});
            } else if (command.action === "discard" && response.status === "ready" && !pendingSave.current) {
                setDraft({});
            }
            setMessage(bindingChanged
                ? command.action === "save" && response.status === "saved"
                    ? "The save completed for the previous editor. The current editor is loaded and its draft is cleared."
                    : "The website or permission changed. The draft was cleared."
                : savedWithoutCurrentState
                    ? "Save completed, but the current website could not be confirmed."
                : olderSameEditorState && command.action === "read"
                    ? "This website status is out of date. Retry reading current website to confirm the latest settings."
                : olderSameEditorState && (response.status === "unavailable" || response.status === "unverified")
                    ? "The save result could not be confirmed. Retry reading current website before retrying the save."
                : command.action === "save" && (response.status === "unavailable" || response.status === "unverified")
                    ? "The save receipt is unresolved. Retry the same operation to reconcile it."
                    : command.action === "discard" && response.status === "ready" && response.state?.previewActive
                        ? "Local draft cleared. A preview from another popup remains active."
                    : responseText(command.action,response.status));
        } finally {
            if (sequence === requestSequence.current) {
                inFlight.current = false;
                if (mounted.current) setBusy(false);
            }
        }
    }

    useEffect(() => {
        mounted.current = true;
        void run({action:"read"});
        return () => {
            mounted.current = false;
            client.current?.close();
        };
    },[]);

    const activation = draft.activation ?? state?.savedActivation ?? "follow-system";
    const brightness = typeof draft.brightness === "number" ? draft.brightness : state?.brightness ?? 100;
    const clearBrightness = draft.brightness === null;
    const hasDraft = Object.keys(draft).length > 0;
    const hasReceiver = !!state?.binding.receiver;
    const websiteReadUnavailable = !!state && state.binding.host !== null && state.revision === null;
    const needsReadRetry = !editorConfirmed || websiteReadUnavailable;
    const pendingForState = !!pendingSave.current && !!state &&
        samePopupEditor(pendingSave.current.editor,state.binding);
    const canToggle = editorConfirmed && !!state && state.storageAvailable && state.permission === "granted" && hasReceiver;
    const previewableDraft = hasDraft && Object.keys(draft).every(key => key === "brightness");
    const canPreview = editorConfirmed && !!state && state.previewAvailable && previewableDraft && !busy && !savePending;
    const canSave = !!state && state.saveAvailable && hasReceiver &&
        (pendingForState || (editorConfirmed && state.revision !== null && !pendingSave.current && hasDraft)) && (!busy || pendingForState);
    const canSaveDefault = canSave && !Object.hasOwn(draft,"activation");

    function save(destination:"host"|"default") {
        if (!state || (!editorConfirmed && !pendingSave.current)) return;
        const existing = pendingSave.current;
        if (destination === "default" && Object.hasOwn(draft,"activation")) return;
        if (!existing && (state.revision === null || !hasDraft)) return;
        const scope = destination === "host"
            ? {kind:"host",host:state.binding.host as string}
            : {kind:"global"};
        let pending = existing;
        if (pending) {
            const sameInput = samePopupEditor(pending.editor,state.binding) &&
                JSON.stringify(pending.command.target.scope) === JSON.stringify(scope) &&
                JSON.stringify(pending.command.edits) === JSON.stringify(draft);
            if (!sameInput) {
                setMessage("Resolve the earlier save before changing or starting another save.");
                return;
            }
        } else {
            const command:SaveCommand = {
                version:1,
                operationID:crypto.randomUUID(),
                baseRevision:state.revision,
                target:{scope,expected:destination === "host" ? state.expectedHost : state.expectedDefault},
                action:"edit",
                edits:{...draft},
            };
            pending = {editor:state.binding,command};
            pendingSave.current = pending;
            setSavePending(true);
        }
        void run({action:"save",binding:state.binding,destination,edits:{...pending.command.edits},command:pending.command});
    }

    return <div class="popup">
        <header>
            <h1>Dark Mode for Safari</h1>
            <p class="host">{editorConfirmed ? state?.binding.host ?? "No confirmed website" : "No confirmed website"}</p>
            {needsReadRetry && <button type="button" disabled={busy} onClick={() => void run({action:"read"})}>
                Retry reading current website
            </button>}
        </header>
        <p class="message" role="status" aria-live="polite">{message}</p>

        <section aria-labelledby="site-status-heading">
            <h2 id="site-status-heading">Current website</h2>
            <dl>
                <dt>Website permission</dt><dd>{state?.permission ?? "Loading"}</dd>
                <dt>Access</dt><dd>{state ? accessName(state) : "Loading"}</dd>
                <dt>Pause Everywhere</dt><dd>{state?.paused === null || !state ? "Unknown" : state.paused ? "On" : "Off"}</dd>
                <dt>Page effect</dt><dd>Not confirmed by this popup</dd>
                <dt>Temporary choice</dt><dd>{state?.temporaryActivation === null || !state ? "None" : state.temporaryActivation ? "On" : "Off"}</dd>
            </dl>
            <div class="button-row">
                <button type="button" disabled={!canToggle || busy} onClick={() => editorConfirmed && state && void run({
                    action:"temporary", binding:state.binding, active:true,
                })}>Temporary On</button>
                <button type="button" disabled={!canToggle || busy} onClick={() => editorConfirmed && state && void run({
                    action:"temporary", binding:state.binding, active:false,
                })}>Temporary Off</button>
                <button type="button" disabled={!canToggle || state?.temporaryActivation === null || busy}
                    onClick={() => editorConfirmed && state && void run({action:"restore",binding:state.binding})}>Restore</button>
            </div>
            <p class="hint">Temporary choices stay with this tab, private context, and host for this browser session.</p>
            <button type="button" class="pause" disabled aria-describedby="pause-help">
                Pause Everywhere: {state?.paused === null || !state ? "Unknown" : state.paused ? "On" : "Off"}
            </button>
            <p id="pause-help" class="hint">Pause changes need native support that is outside this popup.</p>
        </section>

        <section aria-labelledby="saved-heading">
            <h2 id="saved-heading">Saved settings</h2>
            <p>Resolved activation: {state?.savedActivation ?? "Unknown"} ({scopeName(state?.activationScope ?? null)})</p>
            <label for="activation">Activation draft</label>
            <select id="activation" value={activation} disabled={!editorConfirmed || busy || savePending} onChange={event =>
                setDraft(current => ({...current,activation:event.currentTarget.value as ActivationMode}))}>
                <option value="follow-system">Follow System</option>
                <option value="on">Always On</option>
                <option value="off">Always Off</option>
                <option value="schedule" disabled>Schedule (configured elsewhere)</option>
            </select>
            <p>Resolved brightness: {state?.brightness ?? "Unknown"} ({scopeName(state?.brightnessScope ?? null)})</p>
            <label for="brightness">Brightness draft: {clearBrightness ? "inherit saved value" : brightness}</label>
            <input id="brightness" type="range" min="0" max="200" step="1" value={brightness} disabled={!editorConfirmed || busy || savePending}
                onInput={event => setDraft(current => ({...current,brightness:Number(event.currentTarget.value)}))}
                onChange={event => setDraft(current => ({...current,brightness:Number(event.currentTarget.value)}))}/>
            <label class="check-row">
                <input type="checkbox" checked={clearBrightness} disabled={!editorConfirmed || busy || savePending} onChange={event =>
                    setDraft(current => ({...current,brightness:event.currentTarget.checked ? null : state?.brightness ?? 100}))}/>
                Clear the saved brightness field
            </label>
            <div class="button-row">
                <button type="button" disabled={!canPreview} onClick={() => editorConfirmed && state && void run({
                    action:"preview",binding:state.binding,edits:{...draft},
                })}>Preview</button>
                <button type="button" disabled={!state || (!hasDraft && !state.previewActive) || busy || savePending} onClick={() => {
                    if (inFlight.current) return;
                    if (state) void run({action:"discard",binding:state.binding});
                }}>Discard</button>
            </div>
            {state?.binding.privateBrowsing && <p class="hint">Saved changes also apply outside Private Browsing and may sync to your other devices if sync is enabled. Unsaved adjustments stay temporary.</p>}
            <div class="button-row">
                <button type="button" disabled={!canSave} onClick={() => save("host")}>
                    {pendingSave.current?.command.target.scope.kind === "host" ? "Retry save to this host" : "Save to this host"}
                </button>
                <button type="button" disabled={!canSaveDefault} onClick={() => save("default")}>
                    {pendingSave.current?.command.target.scope.kind === "global" ? "Retry save as default" : "Save as default"}
                </button>
            </div>
            {!state?.saveAvailable && <p class="hint">Saving needs website permission and a connected page.</p>}
            {!state?.previewAvailable && <p class="hint">Preview needs a live page receiver and confirmed native access.</p>}
            {state?.previewAvailable && hasDraft && !previewableDraft && <p class="hint">Preview supports brightness edits. Save activation changes to apply them.</p>}
            <p class="hint">A save is shown only after its receipt matches every edited value. A cleared field must be absent from the receipt.</p>
        </section>
    </div>;
}

const root = typeof document === "undefined" ? null : document.getElementById("popup");
if (root) render(<Popup/>,root);
