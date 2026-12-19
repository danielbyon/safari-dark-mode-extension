/** Browser-independent coordinator for one extension document lifetime.
 * Browser identity and native transport are injected so the same authority
 * checks can be exercised without granting the extension site access.
 */
export interface RuntimeIdentity {
    readonly authorized: boolean;
    readonly tab: string | number;
    readonly frame: string | number;
    readonly document: string;
    readonly generation: number;
    readonly privateContext: string | number;
}

export interface RuntimeRequest<T> {
    identity: RuntimeIdentity;
    read(): Promise<T>;
}

export interface RuntimeOptions<T, R, E extends { dispose(): void }> {
    current(): RuntimeIdentity | undefined;
    read(identity: RuntimeIdentity, signal: AbortSignal): Promise<T>;
    resolve(snapshot: T): R;
    apply(resolved: R, isCurrent: () => boolean): E;
    timeoutMs?: number;
}

function sameIdentity(left: RuntimeIdentity | undefined, right: RuntimeIdentity): boolean {
    return left !== undefined && left.tab === right.tab && left.frame === right.frame &&
        left.document === right.document && left.generation === right.generation &&
        left.privateContext === right.privateContext;
}

function captureIdentity(value: RuntimeIdentity | undefined): RuntimeIdentity | undefined {
    if (!value) return undefined;
    const snapshot = Object.freeze({
        authorized: value.authorized,
        tab: value.tab,
        frame: value.frame,
        document: value.document,
        generation: value.generation,
        privateContext: value.privateContext,
    });
    const validIdentifier = (part: string | number) =>
        (typeof part === "string" && part.length > 0) ||
        (typeof part === "number" && Number.isSafeInteger(part) && part >= 0);
    return snapshot.authorized === true && validIdentifier(snapshot.tab) &&
        validIdentifier(snapshot.frame) && typeof snapshot.document === "string" &&
        snapshot.document.length > 0 && Number.isSafeInteger(snapshot.generation) &&
        snapshot.generation >= 0 && validIdentifier(snapshot.privateContext) ? snapshot : undefined;
}

/** Owns at most one renderer effect and rejects work from retired documents. */
export class DocumentRuntime<T, R, E extends { dispose(): void }> {
    readonly #options: RuntimeOptions<T, R, E>;
    #work?: AbortController;
    #effect?: E;
    #closed = false;
    #requestGeneration = 0;

    constructor(options: RuntimeOptions<T, R, E>) {
        this.#options = options;
    }

    async refresh(): Promise<boolean> {
        if (this.#closed) return false;
        const requestGeneration = ++this.#requestGeneration;
        this.#retire();
        if (this.#closed || requestGeneration !== this.#requestGeneration) return false;
        let identity: RuntimeIdentity | undefined;
        try {
            identity = captureIdentity(this.#options.current());
        } catch {
            return false;
        }
        if (this.#closed || requestGeneration !== this.#requestGeneration || !identity) return false;
        const work = new AbortController();
        this.#work = work;
        let authorityLost = false;
        const isCurrent = () => {
            if (authorityLost || this.#closed || this.#work !== work || work.signal.aborted) return false;
            try {
                const current = captureIdentity(this.#options.current());
                const currentDecision = !this.#closed && this.#work === work && !work.signal.aborted &&
                    sameIdentity(current, identity);
                if (!currentDecision) authorityLost = true;
                return currentDecision;
            } catch {
                authorityLost = true;
                return false;
            }
        };
        let timer: ReturnType<typeof setTimeout> | undefined;
        try {
            const timeoutMs = this.#options.timeoutMs ?? 5000;
            const timeout = new Promise<never>((_, reject) => {
                timer = setTimeout(() => {
                    work.abort();
                    reject(new Error("native-read-timeout"));
                }, timeoutMs);
            });
            const snapshot = await Promise.race([this.#options.read(identity, work.signal), timeout]);
            if (!isCurrent()) return false;
            const resolved = this.#options.resolve(snapshot);
            if (!isCurrent()) return false;
            const effect = this.#options.apply(resolved, isCurrent);
            if (!isCurrent()) {
                effect.dispose();
                return false;
            }
            if (this.#closed || this.#work !== work || work.signal.aborted || authorityLost) {
                effect.dispose();
                return false;
            }
            this.#effect = effect;
            return true;
        } catch {
            if (this.#work === work) this.#retire();
            return false;
        } finally {
            if (timer !== undefined) clearTimeout(timer);
        }
    }

    disconnect(): void {
        if (this.#closed) return;
        this.#closed = true;
        this.#requestGeneration++;
        this.#retire();
    }

    #retire(): void {
        const work = this.#work;
        this.#work = undefined;
        const effect = this.#effect;
        this.#effect = undefined;
        try { work?.abort(); } catch { /* Teardown continues after adapter errors. */ }
        try { effect?.dispose(); } catch { /* Teardown remains fail-closed. */ }
    }
}
