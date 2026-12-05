/** A native provider sets the validity boundary. Browser code never extends it. */
export interface AccessResult {
    status: "valid" | "inactive" | "unknown" | "refreshing" | "bridge-failure";
    evidence?: { validUntil: number };
}

export interface PagePolicy {
    active: boolean;
    useMyTheme: boolean;
    preview: boolean;
}

export interface DocumentAuthority {
    grant: "granted" | "denied" | "unknown";
    paused: boolean | undefined;
    access: AccessResult;
    nativeDark: boolean;
    topDocument: string;
    navigation: number;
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

/** Each document supplies its own appearance. A preserved parent can have a transformed child. */
export function documentEligibility(policy: PagePolicy, local: DocumentAuthority, now: number): Reason {
    if (local.grant !== "granted") return "permission";
    if (local.access.status === "inactive") return "access-inactive";
    const end = local.access.evidence?.validUntil;
    if (end === undefined || !Number.isFinite(end) || !(now < end)) return "access-unknown";
    if (local.paused !== false) return "paused";
    if (policy.preview) return "preview";
    if (!policy.active) return "inactive";
    return local.nativeDark && !policy.useMyTheme ? "native-dark" : "active";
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
    /** Call for each observed hostname change, including when the new page will not render. */
    resolve(tab: TabContext, host: string, saved: boolean): boolean {
        const entry = this.entries.get(this.key(tab));
        if (entry?.host === host) return entry.active;
        if (entry) this.forget(tab);
        return saved;
    }
    /** Explicit Restore, closure, and newly created/restored tab identities all reset the entry. */
    forget(tab: TabContext): void {
        this.entries.delete(this.key(tab));
    }
}

/** Keeps the latest native revision for this runtime. A worker restart requires a new native read. */
export class NativeAccess {
    #revision = -1;
    #highestObserved = -1;
    #conflict = -1;
    #native: AccessResult = { status: "unknown" };
    #current: AccessResult = this.#native;
    #recognized = true;
    get result(): AccessResult {
        return this.#current;
    }
    bridgeFailed(): void {
        this.#current = {
            status: "bridge-failure",
            evidence: this.#recognized ? this.#native.evidence : undefined,
        };
    }
    observe(input: unknown): boolean {
        if (!input || typeof input !== "object") return this.#unusable();
        const reply = input as Record<string, unknown>;
        const revision = reply.revision;
        if (
            reply.version !== 1 ||
            typeof revision !== "number" ||
            !Number.isSafeInteger(revision) ||
            revision < 0
        )
            return this.#unusable();
        if (revision < this.#highestObserved || revision === this.#conflict) return false;
        // In this wire version an ordering revision remains meaningful even if its payload is unusable.
        this.#highestObserved = revision;
        const status = reply.status;
        if (status !== "valid" && status !== "inactive" && status !== "unknown" && status !== "refreshing")
            return this.#unusable();
        let evidence: AccessResult["evidence"];
        if (status !== "inactive" && reply.evidence !== undefined) {
            const bound = (reply.evidence as { validUntil?: unknown } | null)?.validUntil;
            if (typeof bound !== "number" || !Number.isFinite(bound)) return this.#unusable();
            evidence = Object.freeze({ validUntil: bound });
        }
        if (status === "valid" && !evidence) return this.#unusable();
        if (
            revision === this.#revision &&
            (this.#native.status !== status || this.#native.evidence?.validUntil !== evidence?.validUntil)
        ) {
            this.#conflict = revision;
            this.#recognized = false;
            this.#current = {
                status: this.#native.status === "inactive" || status === "inactive" ? "inactive" : "unknown",
            };
            return false;
        }
        this.#recognized = true;
        this.#revision = revision;
        this.#native = this.#current = Object.freeze({ status, evidence });
        return true;
    }
    #unusable(): false {
        this.#recognized = false;
        this.#current = { status: "unknown" };
        return false;
    }
}
