import { documentEligibility, type DocumentAuthority, type PagePolicy } from "./activation.ts";
import { sameReceiver, type ReceiverAddress } from "./popup.ts";

interface Decision {
    recipient: ReceiverAddress;
    policy: PagePolicy;
    revision: number;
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
            decision.revision <= this.#revision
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
