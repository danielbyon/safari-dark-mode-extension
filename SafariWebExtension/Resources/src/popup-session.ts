import {TabOverrides, type AccessResult, type TabContext} from "./shared/activation.ts";
import {popupSaveRejected} from "./native-messages.ts";

export const popupChannel = "appearance-popup-v1";
const storageKey = "temporary-activation-v1";
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export interface SessionStorageArea {
    get(key: string): Promise<Record<string, unknown>>;
    set(values: Record<string, unknown>): Promise<void>;
    remove(key: string): Promise<void>;
}

export interface SessionTab {
    id?: number;
    incognito?: boolean;
    url?: string;
}

interface StoredOverride {
    tab: number;
    privateBrowsing: boolean;
    host: string;
    active: boolean;
}
interface StoredSession {
    version: 2;
    sessionID: string;
    overrides: StoredOverride[];
    invalidated: StoredIdentity[];
}
interface StoredIdentity {
    tab: number;
    privateBrowsing: boolean;
}

export interface TemporaryActivationStore {
    readonly ready: Promise<void>;
    readonly sessionID: string | undefined;
    available(): boolean;
    read(tab: number, privateBrowsing: boolean, host: string): boolean | undefined;
    set(tab: number, privateBrowsing: boolean, host: string, active: boolean): Promise<boolean>;
    restore(tab: number, privateBrowsing: boolean): Promise<boolean>;
    observeLocation(tab: number, url: string): Promise<boolean>;
    closeTab(tab: number): Promise<boolean>;
}

function record(value: unknown): value is Record<string, unknown> {
    return value !== null && typeof value === "object" && !Array.isArray(value);
}

function hostOf(url?: string): string | undefined {
    if (!url) return undefined;
    try {
        const parsed = new URL(url);
        return ["https:", "http:"].includes(parsed.protocol) && !parsed.username && !parsed.password
            ? parsed.hostname
            : undefined;
    } catch {
        return undefined;
    }
}

function parseOverride(value: unknown): StoredOverride | undefined {
    if (!record(value) || Object.keys(value).length !== 4 ||
        !Object.hasOwn(value, "tab") || !Object.hasOwn(value, "privateBrowsing") ||
        !Object.hasOwn(value, "host") || !Object.hasOwn(value, "active") ||
        !Number.isSafeInteger(value.tab) || (value.tab as number) < 0 ||
        typeof value.privateBrowsing !== "boolean" || typeof value.active !== "boolean" ||
        typeof value.host !== "string" || hostOf(`https://${value.host}/`) !== value.host) return undefined;
    return {tab:value.tab as number, privateBrowsing:value.privateBrowsing, host:value.host, active:value.active};
}

function parseIdentity(value: unknown): StoredIdentity | undefined {
    if (!record(value) || Object.keys(value).length !== 2 || !Number.isSafeInteger(value.tab) ||
        (value.tab as number) < 0 || typeof value.privateBrowsing !== "boolean") return undefined;
    return {tab:value.tab as number,privateBrowsing:value.privateBrowsing};
}

function identityKey(value: StoredIdentity): string {
    return JSON.stringify([value.tab,value.privateBrowsing]);
}

function parseSession(value: unknown): StoredSession | undefined {
    if (!record(value) || Object.keys(value).length !== 4 ||
        value.version !== 2 || typeof value.sessionID !== "string" || !uuidPattern.test(value.sessionID) ||
        !Array.isArray(value.overrides) || !Array.isArray(value.invalidated)) return undefined;
    const overrides = value.overrides.map(parseOverride);
    const invalidated = value.invalidated.map(parseIdentity);
    if (overrides.some(item => !item) || invalidated.some(item => !item)) return undefined;
    const seen = new Set<string>();
    for (const item of overrides as StoredOverride[]) {
        const key = JSON.stringify([item.tab, item.privateBrowsing]);
        if (seen.has(key)) return undefined;
        seen.add(key);
    }
    for (const item of invalidated as StoredIdentity[]) {
        const key = identityKey(item);
        if (seen.has(`invalidated:${key}`)) return undefined;
        seen.add(`invalidated:${key}`);
    }
    return {version:2, sessionID:value.sessionID, overrides:overrides as StoredOverride[], invalidated:invalidated as StoredIdentity[]};
}

function tabContext(profile: string, tab: number, privateBrowsing: boolean): TabContext {
    return {profile, tab, privateBrowsing};
}

/** Keeps temporary choices in session storage and writes tab invalidations before cleanup. */
export function createTemporaryActivationStore(
    storage: SessionStorageArea | undefined,
    tabs: {query(query: Record<string, unknown>): Promise<SessionTab[]>},
    makeID: () => string = () => crypto.randomUUID(),
): TemporaryActivationStore {
    let usable = false;
    let profile: string | undefined;
    let entries: StoredOverride[] = [];
    let invalidated: StoredIdentity[] = [];
    let queue = Promise.resolve();
    const map = new Map<string, {host:string; active:boolean}>();
    const overrides = new TabOverrides(map);
    const fenced = new Map<string,symbol>();
    const pendingSets = new Map<string,Map<symbol,string>>();
    const startupLocations = new Map<number,Set<string|undefined>>();
    const startupClosedTabs = new Set<number>();
    let startupLocationGeneration = 0;

    function rebuild() {
        map.clear();
        if (!profile) return;
        for (const item of entries) {
            overrides.set(tabContext(profile, item.tab, item.privateBrowsing), item.host, item.active);
        }
    }

    function unavailable() {
        usable = false;
        profile = undefined;
        entries = [];
        invalidated = [];
        map.clear();
    }

    async function clearPersistedSession() {
        unavailable();
        try { await storage?.remove(storageKey); } catch { /* A failed storage area stays unavailable. */ }
    }

    async function initialize() {
        if (!storage) return;
        try {
            const values = await storage.get(storageKey);
            if (!record(values)) throw new Error("invalid-session-storage");
            let state: StoredSession;
            if (!Object.hasOwn(values, storageKey)) {
                const sessionID = makeID();
                if (!uuidPattern.test(sessionID)) throw new Error("invalid-session-id");
                state = {version:2, sessionID, overrides:[], invalidated:[]};
                await storage.set({[storageKey]:state});
            } else {
                const parsed = parseSession(values[storageKey]);
                if (!parsed) throw new Error("invalid-session-state");
                state = parsed;
                let live: SessionTab[] = [];
                let querySucceeded = true;
                if (state.overrides.length) {
                    try { live = await tabs.query({}); }
                    catch { querySucceeded = false; }
                }
                const tombstoned = new Set(state.invalidated.map(identityKey));
                const byID = new Map<number, SessionTab>();
                const duplicate = new Set<number>();
                for (const tab of live) {
                    if (!Number.isSafeInteger(tab.id)) continue;
                    const id = tab.id as number;
                    if (byID.has(id)) duplicate.add(id);
                    else byID.set(id,tab);
                }
                const accepted = querySucceeded ? state.overrides.filter(item => {
                    if (tombstoned.has(identityKey(item))) return false;
                    if (startupClosedTabs.has(item.tab)) return false;
                    if ([...(startupLocations.get(item.tab) ?? [])].some(host => host !== item.host)) return false;
                    const tab = byID.get(item.tab);
                    return !duplicate.has(item.tab) && tab?.incognito === item.privateBrowsing && hostOf(tab.url) === item.host;
                }) : [];
                const rejected = state.overrides.filter(item => !accepted.includes(item))
                    .map(({tab,privateBrowsing}) => ({tab,privateBrowsing}));
                const marked = [...state.invalidated];
                const known = new Set(marked.map(identityKey));
                for (const item of rejected) {
                    const key = identityKey(item);
                    if (!known.has(key)) { known.add(key); marked.push(item); }
                }
                if (marked.length !== state.invalidated.length) {
                    state = {version:2,sessionID:state.sessionID,overrides:state.overrides,invalidated:marked};
                    await storage.set({[storageKey]:state});
                }
                if (state.invalidated.length || accepted.length !== state.overrides.length) {
                    state = {version:2,sessionID:state.sessionID,overrides:accepted,invalidated:[]};
                    await storage.set({[storageKey]:state});
                }
            }
            while (true) {
                const generation = startupLocationGeneration;
                const current = state.overrides.filter(item =>
                    !startupClosedTabs.has(item.tab) &&
                    ![...(startupLocations.get(item.tab) ?? [])].some(host => host !== item.host));
                if (current.length !== state.overrides.length) {
                    state = {version:2,sessionID:state.sessionID,overrides:current,invalidated:[]};
                    await storage.set({[storageKey]:state});
                }
                if (generation === startupLocationGeneration) break;
            }
            profile = state.sessionID;
            entries = state.overrides;
            invalidated = state.invalidated;
            rebuild();
            usable = true;
        } catch {
            await clearPersistedSession();
        }
    }

    /** Persist invalidation first so interrupted cleanup cannot revive the old host choice. */
    function removeWithTombstone(select: (item:StoredOverride) => boolean): Promise<boolean> {
        const ownedFences = new Map<string,symbol>();
        const selected = new Map(entries.filter(select).map(item => [identityKey(item),{tab:item.tab,privateBrowsing:item.privateBrowsing}]));
        for (const [key,sets] of pendingSets) {
            for (const host of sets.values()) {
                if (host !== undefined) {
                    const [tab,privateBrowsing] = JSON.parse(key) as [number,boolean];
                    if (select({tab,privateBrowsing,host,active:true})) selected.set(key,{tab,privateBrowsing});
                }
            }
        }
        for (const key of selected.keys()) {
            const owner = Symbol(key);
            fenced.set(key,owner);
            ownedFences.set(key,owner);
        }
        const operation = queue.then(async () => {
            if (!usable || !storage || !profile) return false;
            const removed = entries.filter(select);
            if (!removed.length) {
                for (const [key,owner] of ownedFences) if (fenced.get(key) === owner) fenced.delete(key);
                return true;
            }
            const next = entries.filter(item => !select(item));
            const markers = [...invalidated];
            const known = new Set(markers.map(identityKey));
            for (const item of removed) {
                const identity = {tab:item.tab,privateBrowsing:item.privateBrowsing};
                const key = identityKey(identity);
                if (!known.has(key)) { known.add(key); markers.push(identity); }
            }
            try {
                await storage.set({[storageKey]:{version:2,sessionID:profile,overrides:entries,invalidated:markers}});
            } catch {
                await clearPersistedSession();
                return false;
            }
            entries = next;
            invalidated = markers;
            rebuild();
            try {
                await storage.set({[storageKey]:{version:2,sessionID:profile,overrides:next,invalidated:[]}});
            } catch {
                unavailable();
                return false;
            }
            invalidated = [];
            for (const item of removed) {
                const key = identityKey(item);
                if (fenced.get(key) === ownedFences.get(key)) fenced.delete(key);
            }
            return true;
        });
        queue = operation.then(() => undefined,() => undefined);
        return operation;
    }

    function mutate(change: (current: StoredOverride[]) => StoredOverride[], pending?:{tab:number;privateBrowsing:boolean;host:string}): Promise<boolean> {
        const key = pending ? identityKey(pending) : undefined;
        const token = key ? Symbol(key) : undefined;
        if (key && token && pending) {
            const writes = pendingSets.get(key) ?? new Map<symbol,string>();
            writes.set(token,pending.host);
            pendingSets.set(key,writes);
        }
        const operation = queue.then(async () => {
            if (!usable || !storage || !profile) return false;
            const next = change(entries);
            if (next.length === entries.length && next.every((item, index) =>
                item.tab === entries[index]?.tab && item.privateBrowsing === entries[index]?.privateBrowsing &&
                item.host === entries[index]?.host && item.active === entries[index]?.active)) return true;
            try {
                await storage.set({[storageKey]:{version:2,sessionID:profile,overrides:next,invalidated:[]}});
            } catch {
                await clearPersistedSession();
                return false;
            }
            entries = next;
            invalidated = [];
            rebuild();
            return true;
        });
        queue = operation.then(() => undefined, () => undefined);
        const releasePending = () => {
            if (!key || !token) return;
            const writes = pendingSets.get(key);
            writes?.delete(token);
            if (!writes?.size) pendingSets.delete(key);
        };
        void operation.then(releasePending,releasePending);
        return operation;
    }

    const ready = initialize();
    return {
        ready,
        get sessionID() { return usable ? profile : undefined; },
        available:() => usable,
        read(tab, privateBrowsing, host) {
            const key = identityKey({tab,privateBrowsing});
            if (!usable || !profile) return undefined;
            const entry = entries.find(item => item.tab === tab && item.privateBrowsing === privateBrowsing);
            const pendingHostMismatch = [...(pendingSets.get(key)?.values() ?? [])]
                .some(pendingHost => pendingHost !== undefined && pendingHost !== host);
            if ((entry && entry.host !== host) || pendingHostMismatch) {
                void removeWithTombstone(item => item.tab === tab && item.privateBrowsing === privateBrowsing && item.host !== host);
                return undefined;
            }
            if (fenced.has(key)) return undefined;
            return overrides.current(tabContext(profile, tab, privateBrowsing), host);
        },
        set(tab, privateBrowsing, host, active) {
            if (!usable || !profile || !Number.isSafeInteger(tab) || tab < 0 ||
                typeof privateBrowsing !== "boolean" || hostOf(`https://${host}/`) !== host ||
                typeof active !== "boolean") return Promise.resolve(false);
            return mutate(current => [
                ...current.filter(item => item.tab !== tab || item.privateBrowsing !== privateBrowsing),
                {tab, privateBrowsing, host, active},
            ],{tab,privateBrowsing,host});
        },
        restore(tab, privateBrowsing) {
            return removeWithTombstone(item => item.tab === tab && item.privateBrowsing === privateBrowsing);
        },
        observeLocation(tab, url) {
            const host = hostOf(url);
            if (!usable) {
                const observed = startupLocations.get(tab) ?? new Set<string|undefined>();
                observed.add(host);
                startupLocations.set(tab,observed);
                startupLocationGeneration++;
            }
            return removeWithTombstone(item => item.tab === tab && item.host !== host);
        },
        closeTab(tab) {
            if (!usable) {
                startupClosedTabs.add(tab);
                startupLocationGeneration++;
            }
            return removeWithTombstone(item => item.tab === tab);
        },
    };
}

/** Identity and saved revision used to reject stale popup commands. */
export interface PopupBinding {
    tab: number;
    profile: string | null;
    session: string | null;
    permissionGeneration: number;
    selectionGeneration: number;
    lifecycleGeneration: number;
    revision: number | null;
    expectedHost: string | null;
    expectedDefault: string | null;
    privateBrowsing: boolean;
    host: string | null;
    url: string | null;
    document: string | null;
    receiver: string | null;
    navigation: number | null;
}

/** Identifies the same tab document and permission epoch while excluding saved revisions. */
export function samePopupEditor(left:PopupBinding|undefined, right:PopupBinding): boolean {
    return !!left && left.tab === right.tab && left.profile === right.profile && left.session === right.session &&
        left.permissionGeneration === right.permissionGeneration && left.selectionGeneration === right.selectionGeneration &&
        left.lifecycleGeneration === right.lifecycleGeneration &&
        left.privateBrowsing === right.privateBrowsing &&
        left.host === right.host && left.url === right.url && left.document === right.document &&
        left.receiver === right.receiver && left.navigation === right.navigation;
}

export function samePopupBinding(left:PopupBinding|undefined, right:PopupBinding): boolean {
    return samePopupEditor(left,right) && left?.revision === right.revision &&
        left?.expectedHost === right.expectedHost && left?.expectedDefault === right.expectedDefault;
}

/** Status shown by a popup while it is bound to one page receiver. */
export interface PopupState {
    binding: PopupBinding;
    storageAvailable: boolean;
    temporaryActivation: boolean | null;
    permission: "granted" | "denied" | "unknown";
    access: AccessResult;
    paused: boolean | null;
    revision: number | null;
    savedActivation: string | null;
    activationScope: Record<string, unknown> | null;
    brightness: number | null;
    brightnessScope: Record<string, unknown> | null;
    expectedHost: string | null;
    expectedDefault: string | null;
    saveAvailable: boolean;
    previewAvailable: boolean;
    previewActive: boolean;
}

export interface PopupRequest {
    type: "popupRequest";
    requestID: string;
    action: "read" | "temporary" | "restore" | "preview" | "discard" | "save";
    binding?: PopupBinding;
    active?: boolean;
    edits?: Record<string, unknown>;
    destination?: "host" | "default";
    command?: SaveCommand;
}

export interface PopupResponse {
    type: "popupResponse";
    requestID: string;
    status: "ready" | "unavailable" | "invalid" | "rejected" | "unverified" | "saved";
    state?: PopupState;
    receiptRevision?: number;
}

export interface PopupClientPort {
    onMessage: {addListener(listener: (message: unknown) => void): void};
    onDisconnect: {addListener(listener: () => void): void};
    postMessage(message: PopupRequest): void;
    disconnect(): void;
}

export type PopupCommand = Omit<PopupRequest, "type" | "requestID">;

export function isPopupBinding(value: unknown): value is PopupBinding {
    if (!record(value) || Object.keys(value).length !== 15 ||
        !Number.isSafeInteger(value.tab) || (value.tab as number) < 0 ||
        (value.profile !== null && (typeof value.profile !== "string" || !value.profile)) ||
        (value.session !== null && (typeof value.session !== "string" || !uuidPattern.test(value.session))) ||
        !Number.isSafeInteger(value.permissionGeneration) || (value.permissionGeneration as number) < 0 ||
        !Number.isSafeInteger(value.selectionGeneration) || (value.selectionGeneration as number) < 0 ||
        !Number.isSafeInteger(value.lifecycleGeneration) || (value.lifecycleGeneration as number) < 0 ||
        (value.revision !== null && (!Number.isSafeInteger(value.revision) || (value.revision as number) < 0)) ||
        (value.expectedHost !== null && typeof value.expectedHost !== "string") ||
        (value.expectedDefault !== null && typeof value.expectedDefault !== "string") ||
        typeof value.privateBrowsing !== "boolean" ||
        (value.document !== null && (typeof value.document !== "string" || !value.document)) ||
        (value.receiver !== null && (typeof value.receiver !== "string" || !value.receiver)) ||
        (value.navigation !== null && (!Number.isSafeInteger(value.navigation) || (value.navigation as number) < 0))) return false;
    if (value.receiver !== null && (value.profile === null || value.document === null || value.navigation === null)) return false;
    if (value.url === null || value.host === null) return value.url === null && value.host === null &&
        value.profile === null && value.document === null && value.receiver === null && value.navigation === null &&
        value.revision === null && value.expectedHost === null && value.expectedDefault === null;
    if (typeof value.url !== "string" || typeof value.host !== "string") return false;
    try {
        const url = new URL(value.url);
        return (url.protocol === "http:" || url.protocol === "https:") && !url.username && !url.password &&
            url.hostname === value.host;
    } catch {
        return false;
    }
}

function validPopupState(value: unknown): value is PopupState {
    if (!record(value) || Object.keys(value).length !== 16 || !isPopupBinding(value.binding) ||
        typeof value.storageAvailable !== "boolean" ||
        (value.temporaryActivation !== null && typeof value.temporaryActivation !== "boolean") ||
        !["granted", "denied", "unknown"].includes(value.permission as string) ||
        !record(value.access) || !["valid", "inactive", "unknown", "refreshing", "bridge-failure"].includes(value.access.status as string) ||
        (value.paused !== null && typeof value.paused !== "boolean") ||
        (value.revision !== null && (!Number.isSafeInteger(value.revision) || (value.revision as number) < 0)) ||
        (value.savedActivation !== null && !["on", "off", "follow-system", "schedule"].includes(value.savedActivation as string)) ||
        (value.activationScope !== null && !record(value.activationScope)) ||
        (value.brightness !== null && (typeof value.brightness !== "number" || !Number.isFinite(value.brightness))) ||
        (value.brightnessScope !== null && !record(value.brightnessScope)) ||
        (value.expectedHost !== null && typeof value.expectedHost !== "string") ||
        (value.expectedDefault !== null && typeof value.expectedDefault !== "string") ||
        typeof value.saveAvailable !== "boolean" ||
        typeof value.previewAvailable !== "boolean" || typeof value.previewActive !== "boolean") return false;
    if (value.revision !== value.binding.revision || value.expectedHost !== value.binding.expectedHost ||
        value.expectedDefault !== value.binding.expectedDefault) return false;
    return true;
}

function popupResponse(value: unknown): value is PopupResponse {
    if (!record(value) || value.type !== "popupResponse" || typeof value.requestID !== "string" ||
        !["ready", "unavailable", "invalid", "rejected", "unverified", "saved"].includes(value.status as string)) return false;
    if (value.receiptRevision !== undefined && (value.status !== "saved" ||
        !Number.isSafeInteger(value.receiptRevision) || (value.receiptRevision as number) < 1)) return false;
    return value.state === undefined || validPopupState(value.state);
}

/** Correlates popup replies and ignores messages for requests that have expired or finished. */
export function createPopupClient(
    port: PopupClientPort,
    makeID: () => string = () => crypto.randomUUID(),
    timeoutMs = 10_000,
) {
    const pending = new Map<string, (response: PopupResponse) => void>();
    let closed = false;

    function failPending() {
        for (const requestID of [...pending.keys()])
            pending.get(requestID)?.({type:"popupResponse",requestID,status:"unavailable"});
    }

    port.onMessage.addListener(message => {
        if (!popupResponse(message)) return;
        pending.get(message.requestID)?.(message);
    });
    port.onDisconnect.addListener(() => {
        closed = true;
        failPending();
    });

    return {
        get isClosed() { return closed; },
        request(command: PopupCommand): Promise<PopupResponse> {
            if (closed) return Promise.resolve({type:"popupResponse", requestID:"", status:"unavailable"});
            let requestID: string;
            try { requestID = makeID(); }
            catch { return Promise.resolve({type:"popupResponse", requestID:"", status:"unavailable"}); }
            if (!uuidPattern.test(requestID) || pending.has(requestID))
                return Promise.resolve({type:"popupResponse", requestID:"", status:"unavailable"});
            return new Promise(resolve => {
                let timer: ReturnType<typeof setTimeout>;
                const finish = (response: PopupResponse) => {
                    if (!pending.delete(requestID)) return;
                    clearTimeout(timer);
                    resolve(response.requestID === requestID ? response :
                        {type:"popupResponse", requestID, status:"unavailable"});
                };
                timer = setTimeout(() => finish({type:"popupResponse", requestID, status:"unavailable"}), timeoutMs);
                pending.set(requestID, finish);
                try {
                    port.postMessage({type:"popupRequest", requestID, ...command});
                } catch {
                    finish({type:"popupResponse", requestID, status:"unavailable"});
                }
            });
        },
        close() {
            if (closed) return;
            closed = true;
            failPending();
            try { port.disconnect(); } catch { /* The popup is already gone. */ }
        },
    };
}

export interface SaveCommand {
    version: 1;
    operationID: string;
    baseRevision: number;
    target: {scope: Record<string, unknown>; expected: string | null};
    action: "edit";
    edits: Record<string, string | number | boolean | null>;
}

export interface SaveReceipt {
    version: number;
    operationID: string | null;
    revision: number;
    scope: Record<string, unknown>;
    incarnation: string | null;
    fields: Record<string, unknown>;
}

/** Validates the immutable command the popup may retry after an ambiguous result. */
export function isSaveCommand(value: unknown): value is SaveCommand {
    if (!record(value) || Object.keys(value).length !== 6 || value.version !== 1 ||
        typeof value.operationID !== "string" || !uuidPattern.test(value.operationID) ||
        !Number.isSafeInteger(value.baseRevision) || (value.baseRevision as number) < 0 ||
        value.action !== "edit" || !record(value.target) || Object.keys(value.target).length !== 2 ||
        !record(value.target.scope) ||
        (value.target.expected !== null && typeof value.target.expected !== "string") ||
        !record(value.edits) || Object.keys(value.edits).length === 0) return false;
    return Object.values(value.edits).every(item => item === null || typeof item === "string" ||
        typeof item === "boolean" || (typeof item === "number" && Number.isFinite(item)));
}

export function sameSaveCommand(left: SaveCommand, right: SaveCommand): boolean {
    return JSON.stringify(left) === JSON.stringify(right);
}

export type SaveOutcome =
    | {status:"saved"; receipt:SaveReceipt}
    | {status:"rejected"}
    | {status:"unverified"}
    | {status:"unavailable"};

/** Accepts a save only when its correlated receipt contains every requested value or clear. */
export function verifyCommittedReceipt(command: SaveCommand, value: unknown): value is SaveReceipt {
    const receiptScope = record(value) ? value.scope : undefined;
    const scopeKind = record(command.target.scope) ? command.target.scope.kind : undefined;
    const expected = command.target.expected;
    const validIncarnation = record(value) && (scopeKind === "global"
        ? expected === "global" && value.incarnation === "global"
        : scopeKind === "host" && typeof value.incarnation === "string" &&
            uuidPattern.test(value.incarnation) && value.incarnation === (expected ?? command.operationID));
    if (!record(value) || value.version !== command.version ||
        value.operationID !== command.operationID || !Number.isSafeInteger(value.revision) ||
        (value.revision as number) <= command.baseRevision ||
        !record(receiptScope) || !record(command.target.scope) ||
        Object.keys(receiptScope).length !== Object.keys(command.target.scope).length ||
        !Object.entries(command.target.scope).every(([key, expected]) => receiptScope[key] === expected) ||
        !validIncarnation ||
        !record(value.fields) || !Object.keys(command.edits).length) return false;
    return matchesSavedFields(command, value.fields);
}

/** Compare explicit overrides, since inherited values may survive a clear. */
export function matchesSavedFields(command: SaveCommand, fields: unknown): boolean {
    if (!record(fields)) return false;
    for (const [field, expected] of Object.entries(command.edits)) {
        if (expected === null) {
            if (Object.hasOwn(fields, field)) return false;
        } else if (!Object.hasOwn(fields, field) || !Object.is(fields[field], expected)) {
            return false;
        }
    }
    return true;
}

/** Keeps the draft unless a fully correlated receipt proves every edited field. */
export async function commitDraft(
    command: SaveCommand,
    write: (command: SaveCommand) => Promise<unknown>,
): Promise<SaveOutcome> {
    let reply: unknown;
    try {
        reply = await write(command);
    } catch {
        return {status:"unavailable"};
    }
    if (reply === popupSaveRejected) return {status:"rejected"};
    return verifyCommittedReceipt(command, reply)
        ? {status:"saved", receipt:reply}
        : {status:"unverified"};
}
