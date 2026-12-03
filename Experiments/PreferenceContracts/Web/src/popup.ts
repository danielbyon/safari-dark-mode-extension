import type { TabContext } from "./activation.ts";
import { addressOf, matches, PreferenceError, storedScope } from "./identity.ts";

export interface ReceiverAddress extends TabContext {
    frame: number;
    document: string;
    connection: string;
}
export interface EditingContext extends ReceiverAddress {
    navigation: number;
    /** Full URL observed by the background for the top frame, including search and fragment. */
    topURL: string;
}

/** One observation per top-level tab, held only for the current browser session. */
export class TopNavigation {
    #document?: string;
    #address?: string;
    #generation = 0;

    observe(document: string, address: string): number {
        if (document !== this.#document || address !== this.#address) {
            this.#document = document;
            this.#address = address;
            this.#generation++;
        }
        return this.#generation;
    }
}
interface Sender {
    id?: string;
    url?: string;
    tab?: unknown;
}
interface PopupRoute {
    extensionID: string;
    url: string;
}
type Value = string | number | boolean | null;
export interface Target {
    scope: { kind: string; host?: string; path?: string; psl?: string; themeID?: string };
    expected: string | null;
}
interface SaveCommand {
    version: 1;
    operationID: string;
    baseRevision: number;
    target: Target;
    action: "edit";
    edits: Record<string, Value>;
}
interface Receipt {
    version: number;
    operationID: string;
    revision: number;
    scope: Target["scope"];
    incarnation: string;
}
type Result = { status: "stale" | "superseded" | "saved" | "unverified" | "pending" };
/** Raised by the trusted transport when the commit outcome is unknown. */
export class UncertainDelivery extends Error {}
type CurrentPage = () => EditingContext | null;
type Write = (command: SaveCommand) => Promise<Receipt>;
interface Admission {
    generation: number;
    destination: "selected" | "global";
    command: SaveCommand;
    inFlight: boolean;
}

export function sameReceiver(a: ReceiverAddress, b: ReceiverAddress): boolean {
    return (
        a.profile === b.profile &&
        a.privateBrowsing === b.privateBrowsing &&
        a.tab === b.tab &&
        a.frame === b.frame &&
        a.document === b.document &&
        a.connection === b.connection
    );
}

function freezeTarget(target: Target): Target {
    return Object.freeze({ expected: target.expected, scope: Object.freeze({ ...target.scope }) });
}

function sameScope(expected: Target["scope"], actual: unknown): boolean {
    if (!actual || typeof actual !== "object") return false;
    const entries = Object.entries(expected);
    return (
        Object.keys(actual).length === entries.length &&
        entries.every(([key, value]) => (actual as Record<string, unknown>)[key] === value)
    );
}

function samePage(bound: EditingContext, observed: EditingContext | null): observed is EditingContext {
    return (
        observed !== null &&
        bound.frame === 0 &&
        sameReceiver(bound, observed) &&
        typeof bound.profile === "string" &&
        bound.profile.length > 0 &&
        typeof bound.privateBrowsing === "boolean" &&
        Number.isSafeInteger(bound.tab) &&
        bound.tab >= 0 &&
        typeof bound.document === "string" &&
        bound.document.length > 0 &&
        typeof bound.connection === "string" &&
        bound.connection.length > 0 &&
        Number.isSafeInteger(bound.navigation) &&
        bound.navigation >= 0 &&
        bound.navigation === observed.navigation &&
        typeof bound.topURL === "string" &&
        bound.topURL === observed.topURL
    );
}

function readCurrent(read: CurrentPage): EditingContext | null {
    try {
        return read() ?? null;
    } catch {
        return null;
    }
}

/** A receiver can navigate away and return to the same URL while its editor is awaiting verification. */
function observedLaterNavigation(bound: EditingContext, observed: EditingContext | null): boolean {
    return (
        observed !== null &&
        sameReceiver(bound, observed) &&
        Number.isSafeInteger(observed.navigation) &&
        observed.navigation > bound.navigation &&
        typeof observed.topURL === "string" &&
        observed.topURL.length > 0
    );
}

/** The shared resolver owns canonical keys and matching. A saved migration is never a popup write target. */
function coversWebsite(candidate: Target["scope"], topURL: string): boolean {
    try {
        const scope = storedScope(candidate);
        return (
            ["domain", "host", "section", "page"].includes(scope.kind) &&
            sameScope(scope, candidate) &&
            matches(scope, addressOf(topURL))
        );
    } catch (error) {
        if (error instanceof PreferenceError) return false;
        throw error;
    }
}

function websiteTarget(candidate: Target, topURL: string): Target | null {
    if (
        !candidate?.scope ||
        !(
            candidate.expected === null ||
            (typeof candidate.expected === "string" && candidate.expected.length > 0)
        )
    ) {
        return null;
    }
    const target = freezeTarget(candidate);
    return coversWebsite(target.scope, topURL) ? target : null;
}

/** Bind using sender metadata from the browser's extension port, never fields from an incoming page message. */
export function openPopup(
    sender: Sender,
    route: PopupRoute,
    context: EditingContext,
    target: Target,
    revision: number,
    current: CurrentPage,
): PopupEditor | null {
    if (sender.id !== route.extensionID || sender.url !== route.url || sender.tab != null) return null;
    const observed = readCurrent(current);
    if (!samePage(context, observed)) return null;
    const selected = websiteTarget(target, observed.topURL);
    return selected && new PopupEditor(observed, selected, revision, current);
}

class PopupEditor {
    readonly #context: EditingContext;
    readonly #current: CurrentPage;
    #target: Target | null;
    #edits: Record<string, Value> = {};
    #generation = 0;
    #closed = false;
    #admission?: Admission;
    #revision: number;
    #base: number;
    constructor(context: EditingContext, target: Target, revision: number, current: CurrentPage) {
        this.#context = Object.freeze({ ...context });
        this.#target = target;
        this.#current = current;
        this.#revision = this.#base = revision;
    }
    get draft(): Record<string, Value> {
        this.#stillOnPage();
        return { ...this.#edits };
    }
    get revision(): number {
        return this.#revision;
    }
    edit(key: string, value: Value): void {
        if (!this.#stillOnPage() || !this.#target) return;
        this.#edits = { ...this.#edits, [key]: value };
        this.#generation++;
    }
    retarget(target: Target): boolean {
        if (!this.#stillOnPage()) return false;
        this.#target = websiteTarget(target, this.#context.topURL);
        // A rejected selection must also prevent a later save from falling back to the previous scope.
        if (!this.#target) this.#edits = {};
        this.#base = this.#revision;
        this.#generation++;
        return this.#target !== null;
    }
    dismiss(): void {
        this.#closed = true;
        this.#edits = {};
        this.#generation++;
    }
    /** New observations advance the view. The draft keeps its original conflict precondition. */
    observeRevision(revision: number): void {
        if (!this.#stillOnPage()) return;
        this.#revision = Math.max(this.#revision, revision);
        if (Object.keys(this.#edits).length === 0) this.#base = this.#revision;
    }
    #stillOnPage(): boolean {
        return this.#observePage(readCurrent(this.#current));
    }
    #observePage(observed: EditingContext | null): observed is EditingContext {
        if (this.#closed) return false;
        if (samePage(this.#context, observed)) return true;
        this.dismiss();
        return false;
    }
    async save(
        destination: "selected" | "global",
        verify: () => Promise<EditingContext | null>,
        write: Write,
    ): Promise<Result> {
        const generation = this.#generation;
        const selected = this.#target;
        if (
            !this.#stillOnPage() ||
            !selected ||
            Object.keys(this.#edits).length === 0 ||
            (destination !== "selected" && destination !== "global")
        )
            return { status: "stale" };
        const ongoing = this.#admission;
        if (ongoing && ongoing.generation === generation && ongoing.destination === destination) {
            if (ongoing.inFlight) return { status: "pending" };
            return this.#dispatch(ongoing, write);
        }
        const target =
            destination === "global"
                ? freezeTarget({ scope: { kind: "global" }, expected: "global" })
                : selected;
        let verified: EditingContext | null;
        try {
            verified = (await verify()) ?? null;
        } catch {
            verified = null;
        }
        if (!this.#stillOnPage()) return { status: "stale" };
        if (generation !== this.#generation) {
            // Even a superseded lookup can establish that every draft for the bound navigation has expired.
            if (observedLaterNavigation(this.#context, verified)) this.dismiss();
            return { status: "stale" };
        }
        if (!this.#observePage(verified) || !coversWebsite(selected.scope, verified.topURL))
            return { status: "stale" };
        const command: SaveCommand = Object.freeze({
            version: 1,
            operationID: crypto.randomUUID(),
            baseRevision: this.#base,
            target,
            action: "edit",
            edits: Object.freeze({ ...this.#edits }),
        });
        // Dispatch in this turn. A later dismissal ends the editor but cannot redirect the admitted command.
        const admission = { generation: ++this.#generation, destination, command, inFlight: false };
        this.#admission = admission;
        return this.#dispatch(admission, write);
    }
    async #dispatch(admission: Admission, write: Write): Promise<Result> {
        const { command } = admission;
        admission.inFlight = true;
        let reply: Receipt;
        try {
            try {
                reply = await write(command);
            } catch (error) {
                if (!(error instanceof UncertainDelivery)) throw error;
                reply = await write(command);
            }
        } catch (error) {
            if (!(error instanceof UncertainDelivery) && this.#admission === admission)
                this.#admission = undefined;
            throw error;
        } finally {
            admission.inFlight = false;
        }
        const stillOnPage = this.#stillOnPage();
        if (
            reply?.version !== 1 ||
            reply.operationID !== command.operationID ||
            !Number.isSafeInteger(reply.revision) ||
            reply.revision <= command.baseRevision ||
            !sameScope(command.target.scope, reply.scope) ||
            typeof reply.incarnation !== "string" ||
            !reply.incarnation ||
            (command.target.expected !== null && command.target.expected !== reply.incarnation)
        )
            return { status: "unverified" };
        if (this.#admission === admission) this.#admission = undefined;
        if (!stillOnPage || admission.generation !== this.#generation) return { status: "superseded" };
        if (this.#target && sameScope(this.#target.scope, reply.scope))
            this.#target = freezeTarget({ scope: this.#target.scope, expected: reply.incarnation });
        this.#edits = {};
        this.observeRevision(reply.revision);
        return { status: "saved" };
    }
}
