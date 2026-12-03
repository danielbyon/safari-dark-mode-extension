import { activationAt, documentEligibility, type DocumentAuthority, type PagePolicy } from "./activation.ts";
import { sameReceiver, type ReceiverAddress } from "./popup.ts";
import { evaluate } from "./resolver.ts";

interface Decision {
    recipient: ReceiverAddress;
    policy: PagePolicy;
    revision: number;
    generation?: number;
    topDocument: string;
    navigation: number;
    editor?: string;
}
type Effect = "active" | "preview";
type Deadline = (delay: number, wake: () => void, signal: AbortSignal) => void;

const wakeAtExpiry: Deadline = (delay, wake, signal) => {
    const timer = setTimeout(wake, Math.min(2_147_483_647, Math.max(0, delay)));
    signal.addEventListener("abort", () => clearTimeout(timer), { once: true });
};
type Hop<T> = { redirect: string } | { value: T };

export type PreferenceRead = { status: "committed"; snapshot: unknown } | { status: "unavailable" };
export interface PreferenceDeliveryContext {
    recipient: ReceiverAddress;
    /** Increase for every fresh evaluation so same-revision environment changes stay ordered. */
    generation: number;
    url: string;
    topDocument: string;
    navigation: number;
    editor?: string;
    systemDark: boolean;
    instant: Date;
    timeZone: string;
    schedule?: { weekdays: number[]; start: number; end: number };
}
type ActivationMode = Parameters<typeof activationAt>[0];
interface ResolvedPreferences {
    revision: number;
    activation: ActivationMode;
    useMyTheme: boolean;
}

function isResolvedPreferences(value: unknown): value is ResolvedPreferences {
    if (!value || typeof value !== "object") return false;
    const candidate = value as Record<string, unknown>;
    return typeof candidate.revision === "number" && Number.isSafeInteger(candidate.revision) && candidate.revision >= 0 &&
        (candidate.activation === "on" || candidate.activation === "off" ||
            candidate.activation === "follow-system" || candidate.activation === "schedule") &&
        typeof candidate.useMyTheme === "boolean";
}

/** A receiver and its cleanup handle belong to one verified browser delivery context. */
export class DocumentReceiver {
    readonly #id: ReceiverAddress;
    readonly #authority: () => DocumentAuthority;
    readonly #now: () => number;
    readonly #apply: (effect: Effect) => () => void;
    readonly #deadline: Deadline;
    #work = new AbortController();
    #release?: () => void;
    #decision?: Decision;
    #revision = -1;
    #generation = -1;
    #closed = false;
    constructor(
        id: ReceiverAddress,
        authority: () => DocumentAuthority,
        now: () => number,
        apply: (effect: Effect) => () => void,
        deadline: Deadline = wakeAtExpiry,
    ) {
        this.#id = { ...id };
        this.#authority = authority;
        this.#now = now;
        this.#apply = apply;
        this.#deadline = deadline;
    }
    deliver(decision: Decision): boolean {
        if (
            this.#closed ||
            !sameReceiver(this.#id, decision.recipient) ||
            !Number.isSafeInteger(decision.revision) ||
            decision.revision < this.#revision ||
            (decision.generation === undefined && decision.revision === this.#revision) ||
            (decision.generation !== undefined &&
                (!Number.isSafeInteger(decision.generation) || decision.generation <= this.#generation))
        )
            return false;
        if (
            decision.revision === this.#revision &&
            this.#decision &&
            decision.policy?.useMyTheme !== this.#decision.policy.useMyTheme
        )
            return false;
        if (
            !decision.topDocument ||
            !Number.isSafeInteger(decision.navigation) ||
            typeof decision.policy?.preview !== "boolean" ||
            typeof decision.policy.active !== "boolean" ||
            typeof decision.policy.useMyTheme !== "boolean"
        )
            return false;
        const local = this.#authority();
        if (local.grant !== "granted") {
            this.disconnect();
            return false;
        }
        if (
            local.topDocument !== decision.topDocument ||
            local.navigation !== decision.navigation ||
            (decision.policy.preview && (!decision.editor || decision.editor !== local.editor))
        )
            return false;
        this.#revision = decision.revision;
        if (decision.generation !== undefined) this.#generation = decision.generation;
        this.#decision = { ...decision, policy: { ...decision.policy } };
        this.refresh();
        return true;
    }
    #eligible(): Effect | undefined {
        const decision = this.#decision;
        if (this.#closed || !decision) return undefined;
        const local = this.#authority();
        if (local.grant !== "granted") {
            this.disconnect();
            return undefined;
        }
        if (
            local.topDocument !== decision.topDocument ||
            local.navigation !== decision.navigation ||
            (decision.policy.preview && (!decision.editor || decision.editor !== local.editor))
        )
            return undefined;
        const reason = documentEligibility(decision.policy, local, this.#now());
        if (reason === "access-unknown" || reason === "access-inactive" || reason === "paused") {
            this.#decision = undefined;
            this.refresh();
        }
        return reason === "preview" || reason === "active" ? reason : undefined;
    }
    /** Reevaluate after a trusted state change. A website signal may request this check only. */
    refresh(): void {
        if (this.#authority().grant !== "granted") {
            this.#closed = true;
            this.#decision = undefined;
        }
        const previous = this.#work;
        const current = new AbortController();
        const dispose = this.#release;
        this.#release = undefined;
        this.#work = current;
        previous.abort();
        dispose?.();
        const effect = this.#eligible();
        if (!effect || current.signal.aborted) return;
        const release = this.#apply(effect);
        if (current.signal.aborted || this.#eligible() !== effect) {
            release();
            return;
        }
        this.#release = release;
        const end = this.#authority().access.evidence?.validUntil;
        if (end !== undefined)
            this.#deadline(
                end - this.#now(),
                () => {
                    if (!current.signal.aborted) this.refresh();
                },
                current.signal,
            );
    }
    disconnect(): void {
        this.#closed = true;
        this.#decision = undefined;
        this.refresh();
    }
    /** The transport must return one hop without automatic redirect following. Nested imports enter here again. */
    async readResource<T>(
        address: string,
        granted: (url: string) => boolean,
        readOne: (url: string, signal: AbortSignal) => Promise<Hop<T>>,
    ): Promise<T | undefined> {
        const { signal } = this.#work;
        const allowed = (url: string) =>
            !signal.aborted && this.#eligible() !== undefined && granted(url) === true;
        const parse = (input: string, base?: string): URL | undefined => {
            try {
                return new URL(input, base);
            } catch {
                return undefined;
            }
        };
        let url = parse(address);
        const visited = new Set<string>();
        while (
            url &&
            (url.protocol === "http:" || url.protocol === "https:") &&
            !url.username &&
            !url.password
        ) {
            const next = url.href;
            if (visited.has(next) || visited.size >= 20 || !allowed(next)) return undefined;
            visited.add(next);
            const reply = await readOne(next, signal);
            // A grant for an earlier origin may have been withdrawn while the last hop was pending.
            if (![...visited].every(allowed)) return undefined;
            if ("value" in reply) return reply.value;
            url = parse(reply.redirect, next);
        }
        return undefined;
    }
}

/** A committed snapshot and its evaluation context must be usable before rendering authority is added.
 * An unusable read or evaluation closes the receiver so owned effects and pending resource reads are retired. */
export function deliverCommittedPreferences(
    receiver: DocumentReceiver,
    context: PreferenceDeliveryContext,
    read: PreferenceRead,
): boolean {
    if (
        !read || typeof read !== "object" ||
        (read.status !== "committed" && read.status !== "unavailable")
    ) {
        receiver.disconnect();
        return false;
    }
    if (read.status === "unavailable") {
        receiver.disconnect();
        return false;
    }
    if (!Number.isSafeInteger(context.generation) || context.generation < 0) {
        receiver.disconnect();
        return false;
    }
    let result: ResolvedPreferences;
    let active: boolean;
    try {
        const resolved: unknown = evaluate({ op: "resolve", source: "committed", url: context.url, saved: read.snapshot });
        if (!isResolvedPreferences(resolved)) {
            receiver.disconnect();
            return false;
        }
        result = resolved;
        active = activationAt(result.activation, context.systemDark, context.instant, context.timeZone, context.schedule);
    } catch {
        receiver.disconnect();
        return false;
    }
    const delivered = receiver.deliver({
        recipient: context.recipient,
        revision: result.revision,
        generation: context.generation,
        topDocument: context.topDocument,
        navigation: context.navigation,
        editor: context.editor,
        policy: {
            active,
            useMyTheme: result.useMyTheme,
            preview: false,
        },
    });
    // A rejected reply cannot replace the current decision. Recheck that decision against local authority.
    if (!delivered) receiver.refresh();
    return delivered;
}
