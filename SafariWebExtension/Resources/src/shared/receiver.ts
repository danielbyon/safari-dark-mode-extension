import { activationAt, documentAuthorityFailure, documentEligibility, type DocumentAuthority, type PagePolicy } from "./activation.ts";
import type { AppearanceChange, NativeAppearanceSource } from "./native-appearance-monitor.ts";
import { sameReceiver, type ReceiverAddress } from "./receiver-address.ts";
type AppearanceValues = {
    mode: "adaptive" | "palette";
    background: string;
    text: string;
    link: string;
    brightness: number;
    contrast: number;
    saturation: number;
    warmth: number;
    imageDimming: number;
};
export type ResolvedAppearance = AppearanceValues & { theme: string };
import { createRendererResourceLoader, ResourceOperationLifetime, type ResourceHop } from "./resource-loader.ts";

export { createRendererResourceLoader } from "./resource-loader.ts";
export type { RendererResourceRequest } from "./resource-loader.ts";

interface Decision {
    recipient: ReceiverAddress;
    policy: PagePolicy;
    revision: number;
    generation?: number;
    topDocument: string;
    navigation: number;
    topLevelURL?: string;
    appearance?: ResolvedAppearance;
    renderAppearance?: ResolvedAppearance;
    renderFallbackFields?: string[];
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
    identity: readonly unknown[];
}

interface AppliedEffectHandle {
    dispose(): void;
    refresh?(sheets?: Iterable<CSSStyleSheet>): unknown;
    invalidateResource?(origin: string): unknown;
}
type AppliedEffectOutput = (() => void) | AppliedEffectHandle;

export interface AppliedEffectContext {
    readonly effect: Effect;
    readonly url: string;
    readonly topLevelURL: string;
    isCurrent(): boolean;
    /** Validate lifetime and authority while the appearance sampler has suspended output. */
    ownsSuspension(): boolean;
    createResourceLoader(
        options: Parameters<typeof createRendererResourceLoader>[1],
    ): ReturnType<typeof createRendererResourceLoader>;
}

function releaseEffect(output: AppliedEffectOutput | undefined): void {
    if (typeof output === "function") output();
    else output?.dispose();
}

function sameIdentity(left: readonly unknown[] | undefined, right: readonly unknown[]): boolean {
    return left !== undefined && left.length === right.length && left.every((value, index) => Object.is(value, right[index]));
}

const wakeAtExpiry: Deadline = (delay, wake, signal) => {
    const timer = setTimeout(wake, Math.min(2_147_483_647, Math.max(0, delay)));
    signal.addEventListener("abort", () => clearTimeout(timer), { once: true });
};
export type PreferenceRead = { status: "committed"; snapshot: unknown } | { status: "unavailable" };
export interface PreferenceDeliveryContext {
    recipient: ReceiverAddress;
    /** Increase for every fresh evaluation so same-revision environment changes stay ordered. */
    generation: number;
    url: string;
    topLevelURL: string;
    topDocument: string;
    navigation: number;
    editor?: string;
    preview?: boolean;
    temporaryActivation?: boolean;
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
    appearance: ResolvedAppearance;
    colorCandidates: Record<"background" | "text" | "link", {value: string; source: unknown}[]>;
    numericCandidates: Record<
        "brightness" | "contrast" | "saturation" | "warmth" | "imageDimming",
        {value: number; source: unknown}[]
    >;
}

const renderRanges = {
    brightness: [0, 200],
    contrast: [0, 200],
    saturation: [0, 200],
    warmth: [0, 100],
    imageDimming: [0, 100],
} as const;

type RenderProjection = {appearance: ResolvedAppearance; fallbackFields: string[]};

function isCandidateList(value: unknown, isValue: (value: unknown) => boolean): value is {value: unknown; source: unknown}[] {
    return Array.isArray(value) && value.every((candidate) => isRecord(candidate) &&
        isValue(candidate.value) && isRecord(candidate.source));
}

function isResolvedRenderCandidates(value: Record<string, unknown>): boolean {
    const colors = value.colorCandidates;
    const numbers = value.numericCandidates;
    if (!isRecord(colors) || !isRecord(numbers)) return false;
    return ["background", "text", "link"].every((field) =>
        isCandidateList(colors[field], (candidate) => typeof candidate === "string" && candidate.length > 0)) &&
        Object.keys(renderRanges).every((field) =>
            isCandidateList(numbers[field], (candidate) => typeof candidate === "number" && Number.isFinite(candidate)));
}

function isRenderableColor(value: string): boolean {
    try {
        const candidate = value.trim();
        // The pinned renderer does not strip CSS comments accepted by CSS.supports.
        if (candidate.includes("/*") || /^(currentcolor|inherit|initial|unset|revert|revert-layer)$/i.test(candidate) || /var\s*\(/i.test(candidate)) {
            return false;
        }
        const css = globalThis.CSS;
        if (typeof css?.supports === "function") return css.supports("color", candidate);
        return /^#[\da-f]{3}(?:[\da-f]{3})?$/i.test(candidate);
    } catch {
        return false;
    }
}

/** Keep scope inheritance in the resolver; this step only selects the first render-safe candidate. */
function renderProjection(resolved: ResolvedPreferences): RenderProjection | undefined {
    const appearance = {...resolved.appearance};
    const fallbackFields: string[] = [];
    for (const field of ["background", "text", "link"] as const) {
        const candidates = resolved.colorCandidates[field];
        const index = candidates.findIndex((candidate) => isRenderableColor(candidate.value));
        if (index < 0) return undefined;
        appearance[field] = candidates[index].value;
        if (index > 0) fallbackFields.push(field);
    }
    for (const [field, range] of Object.entries(renderRanges) as [keyof typeof renderRanges, readonly [number, number]][]) {
        const candidates = resolved.numericCandidates[field];
        const index = candidates.findIndex(({value}) => value >= range[0] && value <= range[1]);
        if (index < 0) return undefined;
        appearance[field] = candidates[index].value;
        if (index > 0) fallbackFields.push(field);
    }
    return {appearance, fallbackFields};
}

function isResolvedPreferences(value: unknown): value is ResolvedPreferences {
    if (!value || typeof value !== "object") return false;
    const candidate = value as Record<string, unknown>;
    return typeof candidate.revision === "number" && Number.isSafeInteger(candidate.revision) && candidate.revision >= 0 &&
        (candidate.activation === "on" || candidate.activation === "off" ||
            candidate.activation === "follow-system" || candidate.activation === "schedule") &&
        typeof candidate.useMyTheme === "boolean" && isResolvedAppearance(candidate.appearance) &&
        isResolvedRenderCandidates(candidate);
}

function isRecord(value: unknown): value is Record<string, unknown> {
    return value !== null && typeof value === "object" && !Array.isArray(value);
}

function isResolvedAppearance(value: unknown): value is ResolvedAppearance {
    if (!isRecord(value)) return false;
    const expected = ["theme", "mode", "background", "text", "link", "brightness", "contrast", "saturation", "warmth", "imageDimming"];
    if (Object.keys(value).length !== expected.length || !expected.every((key) => Object.hasOwn(value, key))) return false;
    return typeof value.theme === "string" && value.theme.length > 0 &&
        (value.mode === "adaptive" || value.mode === "palette") &&
        typeof value.background === "string" && value.background.length > 0 &&
        typeof value.text === "string" && value.text.length > 0 &&
        typeof value.link === "string" && value.link.length > 0 &&
        [value.brightness, value.contrast, value.saturation, value.warmth, value.imageDimming]
            .every((number) => typeof number === "number" && Number.isFinite(number));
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
        typeof value.topLevelURL === "string" && value.topLevelURL.length > 0 &&
        typeof value.topDocument === "string" && value.topDocument.length > 0 &&
        typeof value.navigation === "number" && Number.isSafeInteger(value.navigation) && value.navigation >= 0 &&
        (value.editor === undefined || (typeof value.editor === "string" && value.editor.length > 0)) &&
        (value.preview === undefined || typeof value.preview === "boolean") &&
        (value.temporaryActivation === undefined || typeof value.temporaryActivation === "boolean") &&
        (value.preview !== true || (typeof value.editor === "string" && value.editor.length > 0)) &&
        typeof value.systemDark === "boolean" &&
        isValidInstant(value.instant) &&
        typeof value.timeZone === "string" && value.timeZone.length > 0;
}
/** A receiver and its cleanup handle belong to one verified browser delivery context. */
export class DocumentReceiver {
    readonly #id: ReceiverAddress;
    readonly #authority: () => DocumentAuthority;
    readonly #now: () => number;
    readonly #apply: (
        effect: Effect,
        appearance: ResolvedAppearance | undefined,
        context: AppliedEffectContext,
    ) => AppliedEffectOutput;
    readonly #deadline: Deadline;
    readonly #appearance?: NativeAppearanceSource;
    readonly #rendererConfiguration?: () => unknown;
    #work = new AbortController();
    #resourceOperations: ResourceOperationLifetime;
    #deadlineWake?: AbortController;
    #appliedEffect?: AppliedEffectOutput;
    #lifetimeIdentity?: readonly unknown[];
    #stopObserving?: () => void;
    #decision?: Decision;
    #rendererIdentity?: unknown;
    #hasRendererIdentity = false;
    #resourceGrantEpochs = new Map<string, number>();
    #revision = -1;
    #generation = -1;
    #closed = false;
    #newResourceOperations(work: AbortController): ResourceOperationLifetime {
        return new ResourceOperationLifetime({
            isCurrent: () =>
                !this.#closed && this.#work === work && !work.signal.aborted && this.#eligible() !== undefined,
            grantEpoch: (origin) => this.#resourceGrantEpochs.get(origin) ?? 0,
        });
    }
    #cancelWork(next?: AbortController): void {
        const previous = this.#work;
        const previousResourceOperations = this.#resourceOperations;
        const dispose = this.#appliedEffect;
        const deadlineWake = this.#deadlineWake;
        const stopObserving = this.#stopObserving;
        this.#deadlineWake = undefined;
        this.#appliedEffect = undefined;
        this.#lifetimeIdentity = undefined;
        this.#stopObserving = undefined;
        if (next) {
            this.#work = next;
            this.#resourceOperations = this.#newResourceOperations(next);
        }
        try {
            previousResourceOperations.dispose();
        } catch {
            // Retire the rest of the receiver work if resource cleanup fails.
        }
        try {
            previous.abort();
        } catch {
            // Continue teardown if an abort listener throws.
        }
        try {
            deadlineWake?.abort();
        } catch {
            // Continue teardown if the deadline listener throws.
        }
        try {
            releaseEffect(dispose);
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
        apply: (
            effect: Effect,
            appearance?: ResolvedAppearance,
            context?: AppliedEffectContext,
        ) => AppliedEffectOutput,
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
        this.#resourceOperations = this.#newResourceOperations(this.#work);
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
                typeof value.topLevelURL !== "string" || value.topLevelURL.length === 0 ||
                typeof value.navigation !== "number" || !Number.isSafeInteger(value.navigation) || value.navigation < 0 ||
                !sameReceiver(this.#id, value.recipient)
            ) return false;
        } catch {
            return false;
        }
        const previousRevision = this.#revision;
        const previousGeneration = this.#generation;
        let local: DocumentAuthority;
        try {
            local = this.#authority();
        } catch {
            this.disconnect();
            return false;
        }
        if (this.#closed || this.#revision !== previousRevision || this.#generation !== previousGeneration) return false;
        if (local.grant !== "granted") {
            this.disconnect();
            return false;
        }
        return local.topDocument === value.topDocument && local.navigation === value.navigation &&
            local.topLevelURL === value.topLevelURL;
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
            typeof decision.policy.useMyTheme !== "boolean" ||
            (decision.appearance !== undefined && !isResolvedAppearance(decision.appearance)) ||
            (decision.renderAppearance !== undefined && !isResolvedAppearance(decision.renderAppearance)) ||
            (decision.renderFallbackFields !== undefined &&
                (!Array.isArray(decision.renderFallbackFields) ||
                    !decision.renderFallbackFields.every((field) => typeof field === "string")))
        )
            return false;
        const previousRevision = this.#revision;
        const previousGeneration = this.#generation;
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
        const topLevelURL = decision.topLevelURL ?? local.topLevelURL;
        if (
            local.topDocument !== decision.topDocument ||
            local.navigation !== decision.navigation ||
            typeof topLevelURL !== "string" || topLevelURL.length === 0 || local.topLevelURL !== topLevelURL ||
            (decision.policy.preview && (!decision.editor || decision.editor !== local.editor))
        )
            return false;
        let rendererIdentity: unknown;
        try {
            rendererIdentity = this.#rendererConfiguration?.();
        } catch {
            return false;
        }
        if (this.#closed || this.#revision !== previousRevision || this.#generation !== previousGeneration) return false;
        this.#revision = decision.revision;
        if (decision.generation !== undefined) this.#generation = decision.generation;
        this.#decision = {
            ...decision,
            topLevelURL,
            appearance: decision.appearance ? { ...decision.appearance } : undefined,
            renderAppearance: decision.renderAppearance ? {...decision.renderAppearance} : undefined,
            renderFallbackFields: decision.renderFallbackFields ? [...decision.renderFallbackFields] : undefined,
            policy: { ...decision.policy },
        };
        this.#rendererIdentity = rendererIdentity;
        this.#hasRendererIdentity = this.#rendererConfiguration !== undefined;
        this.refresh();
        return !this.#closed;
    }
    #isCurrentEvaluation(decision: Decision | undefined, generation: number): decision is Decision {
        return !this.#closed && decision !== undefined && this.#decision === decision && this.#generation === generation;
    }
    #evaluate(decision = this.#decision, generation = this.#generation): Evaluation | undefined {
        const isCurrent = () => this.#isCurrentEvaluation(decision, generation);
        try {
            if (!decision || !isCurrent()) return undefined;
            let local = this.#authority();
            if (!isCurrent()) return undefined;
            if (local.grant !== "granted") {
                this.disconnect();
                return undefined;
            }
            const rendererIdentity = this.#rendererConfiguration?.();
            if (!isCurrent()) return undefined;
            if (this.#hasRendererIdentity && !Object.is(rendererIdentity, this.#rendererIdentity)) {
                this.#decision = undefined;
                return undefined;
            }
            if (
                local.topDocument !== decision.topDocument ||
                local.navigation !== decision.navigation ||
                local.topLevelURL !== decision.topLevelURL ||
                (decision.policy.preview && (!decision.editor || decision.editor !== local.editor))
            ) {
                this.#decision = undefined;
                return undefined;
            }
            let reason = documentEligibility(
                decision.policy,
                { ...local, nativeAppearance: "light" },
                this.#now(),
            );
            if (!isCurrent()) return undefined;
            if (reason === "active" && !decision.policy.useMyTheme && !decision.policy.preview) {
                let nativeAppearance = local.nativeAppearance;
                try {
                    nativeAppearance = this.#appearance?.current() ?? nativeAppearance;
                } catch {
                    nativeAppearance = "unknown";
                }
                if (!isCurrent()) return undefined;
                local = this.#authority();
                if (!isCurrent()) return undefined;
                if (local.grant !== "granted") {
                    this.disconnect();
                    return undefined;
                }
                if (
                    local.topDocument !== decision.topDocument ||
                    local.navigation !== decision.navigation ||
                    local.topLevelURL !== decision.topLevelURL ||
                    (decision.policy.preview && (!decision.editor || decision.editor !== local.editor))
                ) {
                    this.#decision = undefined;
                    return undefined;
                }
                const currentRendererIdentity = this.#rendererConfiguration?.();
                if (!isCurrent()) return undefined;
                if (this.#hasRendererIdentity && !Object.is(currentRendererIdentity, this.#rendererIdentity)) {
                    this.#decision = undefined;
                    return undefined;
                }
                reason = documentEligibility(
                    decision.policy,
                    { ...local, nativeAppearance },
                    this.#now(),
                );
                if (!isCurrent()) return undefined;
            }
            if (reason === "access-inactive" || reason === "access-unknown" || reason === "paused") {
                this.#decision = undefined;
                return undefined;
            }
            const validity = local.access.evidence?.validity;
            const effect = reason === "preview" || reason === "active" ? reason : undefined;
            const observe = reason === "preview" || reason === "active" || reason === "native-dark";
            const validUntil = validity?.kind === "finite" && Number.isFinite(validity.validUntil)
                ? validity.validUntil
                : undefined;
            return {
                effect,
                observe,
                validUntil,
                identity: [
                    this.#id.document,
                    decision.revision,
                    decision.generation,
                    decision.topDocument,
                    decision.navigation,
                    decision.editor,
                    decision.policy.active,
                    decision.policy.useMyTheme,
                    decision.policy.preview,
                    decision.appearance,
                    decision.renderAppearance,
                    decision.renderFallbackFields,
                    local.grant,
                    local.paused,
                    local.access.status,
                    validity?.kind,
                    validUntil,
                    effect,
                    observe,
                    this.#rendererIdentity,
                ],
            };
        } catch {
            if (isCurrent()) this.disconnect();
            return undefined;
        }
    }
    #eligible(): Effect | undefined {
        const evaluation = this.#evaluate();
        if (!this.#decision && !this.#closed) this.refresh();
        return evaluation?.effect;
    }
    /** Reevaluate after a trusted state change. A website signal may request this check only. */
    refresh(change?: AppearanceChange): void {
        try {
            if (this.#closed) {
                this.#cancelWork();
                return;
            }
            const decision = this.#decision;
            const generation = this.#generation;
            if (!decision) {
                this.#cancelWork();
                return;
            }
            const workBeforeEvaluation = this.#work;
            const evaluation = this.#evaluate(decision, generation);
            if (!this.#isCurrentEvaluation(decision, generation)) {
                if (!this.#closed && !this.#decision && this.#work === workBeforeEvaluation) this.#cancelWork();
                return;
            }
            if (!evaluation) {
                this.#cancelWork();
                return;
            }
            if (
                !this.#work.signal.aborted &&
                sameIdentity(this.#lifetimeIdentity, evaluation.identity)
            ) {
                const current = this.#work;
                this.#refreshAppliedEffect(change);
                if (
                    current === this.#work && !current.signal.aborted &&
                    this.#isCurrentEvaluation(decision, generation) &&
                    sameIdentity(this.#lifetimeIdentity, evaluation.identity)
                ) {
                    this.#scheduleDeadline(current, evaluation.validUntil);
                }
                return;
            }
            const current = new AbortController();
            this.#cancelWork(current);
            if (!this.#isCurrentEvaluation(decision, generation) || current.signal.aborted || this.#work !== current) return;
            this.#lifetimeIdentity = evaluation.identity;
            const observe = (active: boolean) => {
                if (!active || !this.#appearance) return;
                const stop = this.#appearance.observe(
                    (change) => {
                        if (!current.signal.aborted) this.refresh(change);
                    },
                    current.signal,
                );
                if (current.signal.aborted || this.#work !== current || !this.#isCurrentEvaluation(decision, generation)) {
                    stop();
                    return;
                }
                this.#stopObserving = stop;
            };
            if (!evaluation.effect) {
                observe(evaluation.observe);
                if (!this.#isCurrentEvaluation(decision, generation) || current.signal.aborted || this.#work !== current) return;
                this.#scheduleDeadline(current, evaluation.validUntil);
                return;
            }
            const isCurrent = () => {
                if (
                    current.signal.aborted || this.#work !== current ||
                    !this.#isCurrentEvaluation(decision, generation)
                ) return false;
                const latest = this.#evaluate(decision, generation);
                return Boolean(
                    latest && latest.effect === evaluation.effect &&
                    sameIdentity(latest.identity, evaluation.identity) &&
                    !current.signal.aborted && this.#work === current &&
                    this.#isCurrentEvaluation(decision, generation),
                );
            };
            const context: AppliedEffectContext = {
                effect: evaluation.effect,
                url: decision.topLevelURL ?? "",
                topLevelURL: decision.topLevelURL ?? "",
                isCurrent,
                ownsSuspension: () => {
                    const local = this.#authority();
                    return this.#isCurrentEvaluation(decision, generation) && this.#work === current &&
                        !current.signal.aborted && local.topDocument === decision.topDocument &&
                        local.navigation === decision.navigation && local.topLevelURL === decision.topLevelURL &&
                        documentAuthorityFailure(local, this.#now()) === undefined;
                },
                createResourceLoader: (options) => {
                    const granted = async (url: string) => {
                        if (!isCurrent()) return false;
                        const allowed = await options.granted(url);
                        return allowed && isCurrent();
                    };
                    return createRendererResourceLoader(this, { ...options, granted });
                },
            };
            const appliedEffect = this.#apply(evaluation.effect, decision.renderAppearance ?? decision.appearance, context);
            if (!this.#isCurrentEvaluation(decision, generation) || current.signal.aborted || this.#work !== current) {
                releaseEffect(appliedEffect);
                return;
            }
            this.#appliedEffect = appliedEffect;
            const verified = this.#evaluate(decision, generation);
            if (!this.#isCurrentEvaluation(decision, generation) || current.signal.aborted || this.#work !== current) {
                if (this.#appliedEffect === appliedEffect) {
                    this.#appliedEffect = undefined;
                    releaseEffect(appliedEffect);
                }
                return;
            }
            if (verified?.effect !== evaluation.effect || !verified || !sameIdentity(verified.identity, evaluation.identity)) {
                if (this.#appliedEffect === appliedEffect) {
                    this.#appliedEffect = undefined;
                    releaseEffect(appliedEffect);
                }
                this.#cancelWork();
                if (this.#decision) this.refresh();
                return;
            }
            observe(verified.observe);
            if (!this.#isCurrentEvaluation(decision, generation) || current.signal.aborted || this.#work !== current) return;
            this.#scheduleDeadline(current, verified.validUntil);
        } catch {
            this.disconnect();
        }
    }
    #refreshAppliedEffect(change?: AppearanceChange): void {
        const applied = this.#appliedEffect;
        if (!applied || typeof applied === "function" || !applied.refresh || !change) return;
        if (change.kind === "all-stylesheets") applied.refresh();
        else applied.refresh(change.sheets);
    }
    /** Keep one deadline timer per work lifetime; rescheduling it leaves effects and resource reads alive. */
    #scheduleDeadline(current: AbortController, validUntil: number | undefined): void {
        const previous = this.#deadlineWake;
        this.#deadlineWake = undefined;
        try {
            previous?.abort();
        } catch {
            // Keep the current receiver work if an obsolete timer listener throws.
        }
        if (validUntil === undefined || current.signal.aborted || this.#work !== current) return;
        const deadlineWake = new AbortController();
        this.#deadlineWake = deadlineWake;
        const abortDeadline = () => deadlineWake.abort();
        current.signal.addEventListener("abort", abortDeadline, { once: true });
        deadlineWake.signal.addEventListener("abort", () => {
            current.signal.removeEventListener("abort", abortDeadline);
        }, { once: true });
        this.#deadline(
            validUntil - this.#now(),
            () => {
                if (
                    !current.signal.aborted && !deadlineWake.signal.aborted &&
                    this.#deadlineWake === deadlineWake
                ) this.refresh();
            },
            deadlineWake.signal,
        );
    }
    /** Stop pending reads and release the active effect without consulting document authority. */
    disconnect(): void {
        this.#closed = true;
        this.#decision = undefined;
        this.#cancelWork();
    }
    /** Cancel reads associated with an origin after its trusted resource grant changes. */
    resourceGrantChanged(address: string): void {
        let origin: string;
        try {
            const url = new URL(address);
            if (
                (url.protocol !== "http:" && url.protocol !== "https:") ||
                url.username || url.password
            ) return;
            origin = url.origin;
        } catch {
            return;
        }
        this.#resourceGrantEpochs.set(origin, (this.#resourceGrantEpochs.get(origin) ?? 0) + 1);
        this.#resourceOperations.invalidateOrigin(origin);
        const applied = this.#appliedEffect;
        if (applied) {
            try {
                if (typeof applied === "function" || !applied.invalidateResource) {
                    this.disconnect();
                } else {
                    if (applied.invalidateResource(origin) === false) this.disconnect();
                }
            } catch {
                this.disconnect();
            }
        }
    }
    /** Capture the resource scope owned by the receiver's current work identity. */
    captureResourceLifetime(): ResourceOperationLifetime {
        return this.#resourceOperations;
    }
    /** Recheck a resource grant before consuming a receiver-scoped cache entry. */
    async isResourceAuthorized(
        address: string,
        granted: (url: string) => boolean | Promise<boolean>,
    ): Promise<boolean> {
        const result = await this.#resourceOperations.authorize(address, granted);
        return result.value && result.isCurrent();
    }
    /** The transport must return one hop without automatic redirect following. Nested imports enter here again. */
    async readResource<T>(
        address: string,
        granted: (url: string) => boolean | Promise<boolean>,
        readOne: (url: string, signal: AbortSignal) => Promise<ResourceHop<T>>,
        callerSignal?: AbortSignal,
    ): Promise<T | undefined> {
        const result = await this.#resourceOperations.read(address, granted, readOne, callerSignal);
        return result.isCurrent() ? result.value : undefined;
    }
}

/** Only validated decisions for this document may acquire a renderer lease. */
export function deliverResolvedPreferences(
    receiver: DocumentReceiver,
    context: PreferenceDeliveryContext,
    resolved: unknown,
): boolean {
    if (!receiver.isCurrentDelivery(context)) return false;
    try {
        if (!isUsableDeliveryContext(context) || !isResolvedPreferences(resolved)) {
            receiver.disconnect();
            return false;
        }
        const projection = renderProjection(resolved);
        if (!projection) {
            receiver.disconnect();
            return false;
        }
        const active = context.temporaryActivation ??
            activationAt(resolved.activation, context.systemDark, context.instant, context.timeZone, context.schedule);
        const delivered = receiver.deliver({
            recipient: context.recipient,
            revision: resolved.revision,
            generation: context.generation,
            topDocument: context.topDocument,
            navigation: context.navigation,
            topLevelURL: context.topLevelURL,
            appearance: resolved.appearance,
            renderAppearance: projection.appearance,
            renderFallbackFields: projection.fallbackFields,
            editor: context.editor,
            policy: {
                active,
                useMyTheme: resolved.useMyTheme,
                preview: context.preview === true,
            },
        });
        return delivered;
    } catch {
        receiver.disconnect();
        return false;
    }
}
