/** A native provider supplies finite or explicit no-expiry evidence. Browser code never extends it. */
export type AccessValidity =
    | { kind: "finite"; validUntil: number }
    | { kind: "nonExpiring" };

/** Carries a validity rule after the native result has passed wire validation. */
export interface AccessEvidence {
    validity: AccessValidity;
}

/** Reports access status and retained evidence; bridge-failure is synthesized after a failed native read. */
export interface AccessResult {
    status: "valid" | "inactive" | "unknown" | "refreshing" | "bridge-failure";
    evidence?: AccessEvidence;
}

export interface PagePolicy {
    active: boolean;
    useMyTheme: boolean;
    preview: boolean;
}

/** A document's native color treatment, including an indeterminate result. */
export type NativeAppearance = "light" | "dark" | "unknown";

export interface DocumentAuthority {
    grant: "granted" | "denied" | "unknown";
    paused: boolean | undefined;
    access: AccessResult;
    nativeAppearance: NativeAppearance;
    topDocument: string;
    navigation: number;
    /** Browser-trusted URL of the top document used to resolve inherited preferences. */
    topLevelURL: string;
    editor?: string;
}

export type Reason =
    | "permission"
    | "access-inactive"
    | "access-unknown"
    | "paused"
    | "preview"
    | "inactive"
    | "native-dark"
    | "active";

/** Checks local permission, access, and pause state before applying page policy. */
export function documentAuthorityFailure(local: DocumentAuthority, now: number): Reason | undefined {
    if (local.grant !== "granted") return "permission";
    if (local.access.status === "inactive") return "access-inactive";
    if (!hasRecognizedAccessEvidence(local.access.evidence)) return "access-unknown";
    const validity = local.access.evidence.validity;
    if (validity.kind === "finite") {
        if (!Number.isFinite(validity.validUntil) || !(now < validity.validUntil)) return "access-unknown";
    }
    if (local.paused !== false) return "paused";
    return undefined;
}

/** Each document supplies its own appearance. A preserved parent can have a transformed child. */
export function documentEligibility(policy: PagePolicy, local: DocumentAuthority, now: number): Reason {
    const authorityFailure = documentAuthorityFailure(local, now);
    if (authorityFailure) return authorityFailure;
    if (policy.preview) return "preview";
    if (!policy.active) return "inactive";
    return !policy.useMyTheme && local.nativeAppearance !== "light" ? "native-dark" : "active";
}

interface Schedule {
    weekdays: number[];
    start: number;
    end: number;
}
const week = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
function minute(value: number): boolean {
    return Number.isInteger(value) && value >= 0 && value < 1440;
}

export function activationAt(
    mode: "on" | "off" | "follow-system" | "schedule",
    systemDark: boolean,
    instant: Date,
    timeZone: string,
    schedule?: Schedule,
): boolean {
    if (mode !== "schedule") return mode === "on" || (mode === "follow-system" && systemDark);
    if (
        !schedule ||
        !minute(schedule.start) ||
        !minute(schedule.end) ||
        schedule.start === schedule.end ||
        !Array.isArray(schedule.weekdays) ||
        !schedule.weekdays.every((day) => Number.isInteger(day) && day >= 0 && day < 7)
    )
        return false;
    let parts: Intl.DateTimeFormatPart[];
    try {
        parts = new Intl.DateTimeFormat("en-US", {
            weekday: "short",
            hour: "numeric",
            minute: "numeric",
            hourCycle: "h23",
            timeZone,
        }).formatToParts(instant);
    } catch (error) {
        if (error instanceof RangeError) return false;
        throw error;
    }
    const part = (name: string) => parts.find((p) => p.type === name)?.value ?? "";
    const day = week.indexOf(part("weekday"));
    const time = Number(part("hour")) * 60 + Number(part("minute"));
    if (schedule.start < schedule.end)
        return schedule.weekdays.includes(day) && time >= schedule.start && time < schedule.end;
    if (time >= schedule.start) return schedule.weekdays.includes(day);
    return time < schedule.end && schedule.weekdays.includes((day + 6) % 7);
}

export interface TabContext {
    profile: string;
    privateBrowsing: boolean;
    tab: number;
}
interface Override {
    host: string;
    active: boolean;
}

/** Supply memory scoped to one browser session. Only explicitly overridden tabs acquire an entry. */
export class TabOverrides {
    private entries: Map<string, Override>;
    constructor(entries: Map<string, Override>) {
        this.entries = entries;
    }
    private key(tab: TabContext): string {
        return JSON.stringify([tab.profile, tab.privateBrowsing, tab.tab]);
    }
    set(tab: TabContext, host: string, active: boolean): void {
        this.entries.set(this.key(tab), { host, active });
    }
    /** Returns the temporary choice for this host and removes an override after a host change. */
    current(tab: TabContext, host: string): boolean | undefined {
        const entry = this.entries.get(this.key(tab));
        if (entry?.host === host) return entry.active;
        if (entry) this.forget(tab);
        return undefined;
    }
    /** Call for each observed hostname change, including when the new page will not render. */
    resolve(tab: TabContext, host: string, saved: boolean): boolean {
        return this.current(tab, host) ?? saved;
    }
    /** Explicit Restore, closure, and newly created/restored tab identities all reset the entry. */
    forget(tab: TabContext): void {
        this.entries.delete(this.key(tab));
    }
}

function isRecord(value: unknown): value is Record<string, unknown> {
    return value !== null && typeof value === "object" && !Array.isArray(value);
}

const requestIDPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function hasExactKeys(value: Record<string, unknown>, keys: string[]): boolean {
    const actual = Object.keys(value);
    return actual.length === keys.length && keys.every((key) => Object.hasOwn(value, key));
}

function hasRecognizedAccessEvidence(value: AccessEvidence | undefined): value is AccessEvidence {
    if (!isRecord(value) || !isRecord(value.validity)) return false;
    if (value.validity.kind === "finite") return Number.isFinite(value.validity.validUntil);
    return value.validity.kind === "nonExpiring";
}

function parseEvidence(version: 1 | 2 | 3, value: unknown): AccessEvidence | undefined | null {
    if (value === undefined) return undefined;
    if (!isRecord(value)) return null;

    if (version === 1) {
        const validUntil = value.validUntil;
        if (typeof validUntil !== "number" || !Number.isFinite(validUntil)) return null;
        return Object.freeze({ validity: Object.freeze({ kind: "finite", validUntil }) });
    }

    if (!hasExactKeys(value, ["validity"]) || !isRecord(value.validity)) return null;
    const validity = value.validity;
    if (validity.kind === "finite") {
        const validUntil = validity.validUntil;
        if (
            !hasExactKeys(validity, ["kind", "validUntil"]) ||
            typeof validUntil !== "number" ||
            !Number.isFinite(validUntil)
        )
            return null;
        return Object.freeze({ validity: Object.freeze({ kind: "finite", validUntil }) });
    }
    if (validity.kind === "nonExpiring" && hasExactKeys(validity, ["kind"]))
        return Object.freeze({ validity: Object.freeze({ kind: "nonExpiring" }) });
    return null;
}

function sameEvidence(left: AccessEvidence | undefined, right: AccessEvidence | undefined): boolean {
    if (!left || !right) return left === right;
    if (left.validity.kind !== right.validity.kind) return false;
    return left.validity.kind === "nonExpiring" ||
        (right.validity.kind === "finite" && left.validity.validUntil === right.validity.validUntil);
}

/** Keeps validated native access in revision order. A worker restart requires a new native read. */
export class NativeAccess {
    #revision = -1;
    #highestObserved = -1;
    #conflict = -1;
    #pendingRequestID?: string;
    #lastRequestID?: string;
    #native: AccessResult = { status: "unknown" };
    #current: AccessResult = this.#native;
    #recognized = true;
    get result(): AccessResult {
        return this.#current;
    }
    /** Marks the StoreKit read whose reply may update access. */
    beginRequest(requestID: string): boolean {
        const normalized = typeof requestID === "string" ? requestID.toLowerCase() : "";
        if (!requestIDPattern.test(normalized) || normalized === this.#lastRequestID) {
            this.#pendingRequestID = undefined;
            return false;
        }
        this.#lastRequestID = normalized;
        this.#pendingRequestID = normalized;
        return true;
    }
    /** Retains finite evidence for downstream expiry checks and fences the latest observed revision. */
    bridgeFailed(): void {
        this.#pendingRequestID = undefined;
        const evidence = this.#native.evidence;
        this.#conflict = Math.max(this.#conflict, this.#highestObserved);
        this.#current = {
            status: "bridge-failure",
            evidence: this.#recognized && evidence?.validity.kind === "finite" ? evidence : undefined,
        };
    }
    /** Accepts a reply only for the latest request, then checks its revision and evidence. */
    observe(input: unknown): boolean {
        let revision: number | undefined;
        try {
            if (!isRecord(input)) return false;
            const requestID = input.requestID;
            if (
                typeof requestID !== "string" ||
                !requestIDPattern.test(requestID) ||
                requestID.toLowerCase() !== this.#pendingRequestID
            )
                return false;
            this.#pendingRequestID = undefined;

            const candidate = input.revision;
            if (typeof candidate !== "number" || !Number.isSafeInteger(candidate) || candidate < 0)
                return this.#unusable();
            revision = candidate;
            if (revision < this.#highestObserved || revision === this.#conflict) return false;
            if (revision > this.#highestObserved) {
                this.#highestObserved = revision;
                this.#conflict = -1;
            }

            const version = input.version;
            if (version !== 1 && version !== 2 && version !== 3) return this.#unusable(revision);
            const status = input.status;
            if (status !== "valid" && status !== "inactive" && status !== "unknown" && status !== "refreshing")
                return this.#unusable(revision);
            const evidence = status === "inactive" ? undefined : parseEvidence(version, input.evidence);
            if (evidence === null || (status === "valid" && !evidence)) return this.#unusable(revision);

            if (revision === this.#revision) {
                if (this.#native.status !== status || !sameEvidence(this.#native.evidence, evidence))
                    return this.#unusable(revision);
                this.#recognized = true;
                this.#current = this.#native;
                return true;
            }
            this.#recognized = true;
            this.#revision = revision;
            this.#native = this.#current = Object.freeze({ status, evidence });
            return true;
        } catch {
            return this.#unusable(revision);
        }
    }
    #unusable(revision?: number): false {
        const poisonedRevision = revision ?? (this.#highestObserved >= 0 ? this.#highestObserved : undefined);
        if (poisonedRevision !== undefined) this.#conflict = poisonedRevision;
        this.#recognized = false;
        this.#current = { status: "unknown" };
        return false;
    }
}
