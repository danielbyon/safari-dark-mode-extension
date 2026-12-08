import { activationAt, documentAuthorityFailure, documentEligibility, type DocumentAuthority, type PagePolicy } from "./activation.ts";
import type { NativeAppearanceSource } from "./native-appearance-monitor.ts";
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
interface ReceiverEnvironment {
    appearance?: NativeAppearanceSource;
    rendererConfiguration?: () => unknown;
}
interface Evaluation {
    effect?: Effect;
    observe: boolean;
    validUntil?: number;
}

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

function isRecord(value: unknown): value is Record<string, unknown> {
    return value !== null && typeof value === "object" && !Array.isArray(value);
}

function isReceiverAddress(value: unknown): value is ReceiverAddress {
    if (!isRecord(value)) return false;
    return typeof value.profile === "string" && value.profile.length > 0 &&
        typeof value.privateBrowsing === "boolean" &&
        typeof value.tab === "number" && Number.isSafeInteger(value.tab) && value.tab >= 0 &&
        typeof value.frame === "number" && Number.isSafeInteger(value.frame) && value.frame >= 0 &&
        typeof value.document === "string" && value.document.length > 0 &&
        typeof value.connection === "string" && value.connection.length > 0;
}

function isValidInstant(value: unknown): value is Date {
    try {
        return Number.isFinite(Date.prototype.getTime.call(value));
    } catch {
        return false;
    }
}

/** Validate delivery fields after the request is tied to this receiver and document. */
function isUsableDeliveryContext(value: unknown): boolean {
    if (!isRecord(value) || !isReceiverAddress(value.recipient)) return false;
    return typeof value.generation === "number" && Number.isSafeInteger(value.generation) && value.generation >= 0 &&
        typeof value.url === "string" && value.url.length > 0 &&
        typeof value.topDocument === "string" && value.topDocument.length > 0 &&
        typeof value.navigation === "number" && Number.isSafeInteger(value.navigation) && value.navigation >= 0 &&
        typeof value.systemDark === "boolean" &&
        isValidInstant(value.instant) &&
        typeof value.timeZone === "string" && value.timeZone.length > 0;
}
/** A receiver and its cleanup handle belong to one verified browser delivery context. */
export class DocumentReceiver {
    readonly #id: ReceiverAddress;
    readonly #authority: () => DocumentAuthority;
    readonly #now: () => number;
    readonly #apply: (effect: Effect) => () => void;
    readonly #deadline: Deadline;
    readonly #appearance?: NativeAppearanceSource;
    readonly #rendererConfiguration?: () => unknown;
    #work = new AbortController();
    #release?: () => void;
    #stopObserving?: () => void;
    #decision?: Decision;
    #rendererIdentity?: unknown;
    #hasRendererIdentity = false;
    #revision = -1;
    #generation = -1;
    #closed = false;
    #cancelWork(next?: AbortController): void {
        const previous = this.#work;
        const dispose = this.#release;
        const stopObserving = this.#stopObserving;
        this.#release = undefined;
        this.#stopObserving = undefined;
        if (next) this.#work = next;
        try {
            previous.abort();
        } catch {
            // Continue teardown if an abort listener throws.
        }
        try {
            dispose?.();
        } catch {
            // Keep the receiver closed if a release callback throws.
        }
        try {
            stopObserving?.();
        } catch {
            // Continue teardown if an observer cleanup callback throws.
        }
    }
    constructor(
        id: ReceiverAddress,
        authority: () => DocumentAuthority,
        now: () => number,
        apply: (effect: Effect) => () => void,
        deadline: Deadline = wakeAtExpiry,
        environment: ReceiverEnvironment = {},
    ) {
        this.#id = { ...id };
        this.#authority = authority;
        this.#now = now;
        this.#apply = apply;
        this.#deadline = deadline;
        this.#appearance = environment.appearance;
        this.#rendererConfiguration = environment.rendererConfiguration;
    }
    /** Check that a committed read belongs to this receiver and its current document.
     * A stale or malformed identity returns false without cancelling current work.
     */
    isCurrentDelivery(value: unknown): boolean {
        try {
            if (
                this.#closed || !isRecord(value) || !isReceiverAddress(value.recipient) ||
                typeof value.generation !== "number" || !Number.isSafeInteger(value.generation) ||
                value.generation < 0 || value.generation <= this.#generation ||
                typeof value.topDocument !== "string" || value.topDocument.length === 0 ||
                typeof value.navigation !== "number" || !Number.isSafeInteger(value.navigation) || value.navigation < 0 ||
                !sameReceiver(this.#id, value.recipient)
            ) return false;
        } catch {
            return false;
        }
        let local: DocumentAuthority;
        try {
            local = this.#authority();
        } catch {
            this.disconnect();
            return false;
        }
        if (local.grant !== "granted") {
            this.disconnect();
            return false;
        }
        return local.topDocument === value.topDocument && local.navigation === value.navigation;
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
        let local: DocumentAuthority;
        try {
            local = this.#authority();
        } catch {
            this.disconnect();
            return false;
        }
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
        let rendererIdentity: unknown;
        try {
            rendererIdentity = this.#rendererConfiguration?.();
        } catch {
            return false;
        }
        this.#revision = decision.revision;
        if (decision.generation !== undefined) this.#generation = decision.generation;
        this.#decision = { ...decision, policy: { ...decision.policy } };
        this.#rendererIdentity = rendererIdentity;
        this.#hasRendererIdentity = this.#rendererConfiguration !== undefined;
        this.refresh();
        return !this.#closed;
    }
    #evaluate(): Evaluation | undefined {
        try {
            const decision = this.#decision;
            if (this.#closed || !decision) return undefined;
            const local = this.#authority();
            if (local.grant !== "granted") {
                this.disconnect();
                return undefined;
            }
            if (this.#hasRendererIdentity && !Object.is(this.#rendererConfiguration?.(), this.#rendererIdentity)) {
                this.#decision = undefined;
                return undefined;
            }
            if (
                local.topDocument !== decision.topDocument ||
                local.navigation !== decision.navigation ||
                (decision.policy.preview && (!decision.editor || decision.editor !== local.editor))
            ) {
                this.#decision = undefined;
                return undefined;
            }
            if (documentAuthorityFailure(local, this.#now())) {
                this.#decision = undefined;
                return undefined;
            }
            let reason = documentEligibility(
                decision.policy,
                { ...local, nativeAppearance: "light" },
                this.#now(),
            );
            if (reason === "active" && !decision.policy.useMyTheme && !decision.policy.preview) {
                let nativeAppearance = local.nativeAppearance;
                try {
                    nativeAppearance = this.#appearance?.current() ?? nativeAppearance;
                } catch {
                    nativeAppearance = "unknown";
                }
                reason = documentEligibility(decision.policy, { ...local, nativeAppearance }, this.#now());
            }
            const validity = local.access.evidence?.validity;
            return {
                effect: reason === "preview" || reason === "active" ? reason : undefined,
                observe: reason === "preview" || reason === "active" || reason === "native-dark",
                validUntil: validity?.kind === "finite" && Number.isFinite(validity.validUntil)
                    ? validity.validUntil
                    : undefined,
            };
        } catch {
            this.disconnect();
            return undefined;
        }
    }
    #eligible(): Effect | undefined {
        const evaluation = this.#evaluate();
        if (!this.#decision && !this.#closed) this.refresh();
        return evaluation?.effect;
    }
    /** Reevaluate after a trusted state change. A website signal may request this check only. */
    refresh(): void {
        try {
            if (this.#closed) {
                this.#cancelWork();
                return;
            }
            const current = new AbortController();
            const evaluation = this.#evaluate();
            if (this.#closed) return;
            this.#cancelWork(current);
            if (!evaluation || current.signal.aborted || this.#work !== current) return;
            const observe = (active: boolean) => {
                if (!active || !this.#appearance) return;
                this.#stopObserving = this.#appearance.observe(
                    () => {
                        if (!current.signal.aborted) this.refresh();
                    },
                    current.signal,
                );
            };
            if (!evaluation.effect) {
                observe(evaluation.observe);
                this.#scheduleDeadline(current, evaluation.validUntil);
                return;
            }
            const release = this.#apply(evaluation.effect);
            if (current.signal.aborted || this.#work !== current || this.#closed) {
                release();
                return;
            }
            this.#release = release;
            const verified = this.#evaluate();
            if (verified?.effect !== evaluation.effect) {
                if (this.#release === release) {
                    this.#release = undefined;
                    release();
                }
                if (this.#decision) {
                    observe(verified?.observe === true);
                    if (verified?.observe) this.#scheduleDeadline(current, verified.validUntil);
                } else {
                    this.#cancelWork();
                }
                return;
            }
            observe(verified.observe);
            this.#scheduleDeadline(current, verified.validUntil);
        } catch {
            this.disconnect();
        }
    }
    #scheduleDeadline(current: AbortController, validUntil: number | undefined): void {
        if (validUntil === undefined) return;
        this.#deadline(
            validUntil - this.#now(),
            () => {
                if (!current.signal.aborted) this.refresh();
            },
            current.signal,
        );
    }
    /** Stop pending reads and release the active effect without consulting document authority. */
    disconnect(): void {
        this.#closed = true;
        this.#decision = undefined;
        this.#cancelWork();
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

/** Resolve a read tied to this receiver’s current request and document. */
export function deliverCommittedPreferences(
    receiver: DocumentReceiver,
    context: PreferenceDeliveryContext,
    read: PreferenceRead,
): boolean {
    if (!receiver.isCurrentDelivery(context)) return false;
    try {
        if (!isUsableDeliveryContext(context) || !isRecord(read) ||
            (read.status !== "committed" && read.status !== "unavailable")) {
            receiver.disconnect();
            return false;
        }
        if (read.status === "unavailable") {
            receiver.disconnect();
            return false;
        }
        const resolved: unknown = evaluate({ op: "resolve", source: "committed", url: context.url, saved: read.snapshot });
        if (!isResolvedPreferences(resolved)) {
            receiver.disconnect();
            return false;
        }
        const active = activationAt(resolved.activation, context.systemDark, context.instant, context.timeZone, context.schedule);
        const delivered = receiver.deliver({
            recipient: context.recipient,
            revision: resolved.revision,
            generation: context.generation,
            topDocument: context.topDocument,
            navigation: context.navigation,
            editor: context.editor,
            policy: {
                active,
                useMyTheme: resolved.useMyTheme,
                preview: false,
            },
        });
        return delivered;
    } catch {
        receiver.disconnect();
        return false;
    }
}
