export type ResourceHop<T> = {redirect: string} | {value: T};

export interface RendererResourceRequest {
    url: string;
    responseType: "data-url" | "text";
    mimeType?: string;
    origin?: string;
}

interface ResourceOperation {
    controller: AbortController;
    origins: Set<string>;
    epochs: Map<string, number>;
    lifetimeAbort: () => void;
    callerAbort?: () => void;
    callerSignal?: AbortSignal;
}

/** Keeps captured grant epochs available for a caller's post-await check. */
interface ResourceOperationResult<T> {
    value: T;
    isCurrent(): boolean;
}

export interface ResourceOperationOwner {
    /** The receiver supplies document eligibility for this immutable work identity. */
    isCurrent(): boolean;
    grantEpoch(origin: string): number;
}

/**
 * Keeps permission checks and transport work inside one receiver work lifetime.
 * The owning DocumentReceiver supplies document eligibility; this scope tracks
 * resource grant epochs and retires its pending operations when that work ends.
 */
export class ResourceOperationLifetime {
    readonly #owner: ResourceOperationOwner;
    readonly #controller = new AbortController();
    readonly #operations = new Set<ResourceOperation>();
    #disposed = false;

    constructor(owner: ResourceOperationOwner) {
        this.#owner = owner;
    }

    isCurrent(): boolean {
        if (this.#disposed || this.#controller.signal.aborted) return false;
        try {
            return this.#owner.isCurrent();
        } catch {
            return false;
        }
    }

    invalidateOrigin(origin: string): void {
        for (const operation of this.#operations) {
            if (operation.origins.has(origin)) operation.controller.abort();
        }
    }

    async authorize(
        address: string,
        granted: (url: string) => boolean | Promise<boolean>,
        callerSignal?: AbortSignal,
    ): Promise<ResourceOperationResult<boolean>> {
        const operation = this.#begin(callerSignal);
        try {
            const permitted = await this.#allowed(operation, address, granted);
            return this.#result(operation, permitted && this.#current(operation));
        } finally {
            this.#end(operation);
        }
    }

    async read<T>(
        address: string,
        granted: (url: string) => boolean | Promise<boolean>,
        readOne: (
            url: string,
            signal: AbortSignal,
            isCurrent: () => boolean,
        ) => Promise<ResourceHop<T> | undefined>,
        callerSignal?: AbortSignal,
    ): Promise<ResourceOperationResult<T | undefined>> {
        const operation = this.#begin(callerSignal);
        const visited = new Set<string>();
        let url = this.#parse(address);
        try {
            while (
                url &&
                (url.protocol === "http:" || url.protocol === "https:") &&
                !url.username &&
                !url.password
            ) {
                const next = url.href;
                if (visited.has(next) || visited.size >= 20) return this.#result(operation, undefined);
                const permitted = await this.#allowed(operation, next, granted);
                if (!permitted || !this.#current(operation)) return this.#result(operation, undefined);
                visited.add(next);

                let reply: ResourceHop<T> | undefined;
                try {
                    if (!this.#current(operation)) return this.#result(operation, undefined);
                    const pending = readOne(next, operation.controller.signal, () => this.#current(operation));
                    reply = await pending;
                } catch (error) {
                    if (!this.#current(operation)) return this.#result(operation, undefined);
                    throw error;
                }
                if (!reply || !this.#current(operation)) return this.#result(operation, undefined);

                for (const visitedURL of visited) {
                    const stillPermitted = await this.#allowed(operation, visitedURL, granted);
                    if (!stillPermitted || !this.#current(operation)) return this.#result(operation, undefined);
                }
                if (!this.#current(operation)) return this.#result(operation, undefined);

                if ("value" in reply) return this.#result(operation, reply.value);
                url = this.#parse(reply.redirect, next);
            }
            return this.#result(operation, undefined);
        } finally {
            this.#end(operation);
        }
    }

    dispose(): void {
        if (this.#disposed) return;
        this.#disposed = true;
        this.#controller.abort();
    }

    #begin(callerSignal?: AbortSignal): ResourceOperation {
        const operation: ResourceOperation = {
            controller: new AbortController(),
            origins: new Set(),
            epochs: new Map(),
            lifetimeAbort: () => operation.controller.abort(),
            callerSignal,
        };
        operation.callerAbort = () => operation.controller.abort();
        if (this.#controller.signal.aborted) operation.lifetimeAbort();
        else this.#controller.signal.addEventListener("abort", operation.lifetimeAbort, {once: true});
        if (callerSignal?.aborted) operation.callerAbort();
        else callerSignal?.addEventListener("abort", operation.callerAbort, {once: true});
        this.#operations.add(operation);
        return operation;
    }

    #end(operation: ResourceOperation): void {
        this.#operations.delete(operation);
        this.#controller.signal.removeEventListener("abort", operation.lifetimeAbort);
        if (operation.callerAbort) {
            operation.callerSignal?.removeEventListener("abort", operation.callerAbort);
        }
    }

    #current(operation: ResourceOperation): boolean {
        if (operation.controller.signal.aborted || operation.callerSignal?.aborted || !this.isCurrent()) return false;
        try {
            for (const [origin, epoch] of operation.epochs) {
                if (this.#owner.grantEpoch(origin) !== epoch) return false;
            }
            return true;
        } catch {
            return false;
        }
    }

    #result<T>(operation: ResourceOperation, value: T): ResourceOperationResult<T> {
        return {value, isCurrent: () => this.#current(operation)};
    }

    async #allowed(
        operation: ResourceOperation,
        address: string,
        granted: (url: string) => boolean | Promise<boolean>,
    ): Promise<boolean> {
        const url = this.#parse(address);
        if (!url || (url.protocol !== "http:" && url.protocol !== "https:") || url.username || url.password) {
            return false;
        }
        const origin = url.origin;
        if (!operation.epochs.has(origin)) {
            try {
                operation.epochs.set(origin, this.#owner.grantEpoch(origin));
            } catch {
                return false;
            }
        }
        operation.origins.add(origin);
        if (!this.#current(operation)) return false;
        let permitted: boolean;
        try {
            permitted = await granted(url.href);
        } catch {
            return false;
        }
        return permitted === true && this.#current(operation);
    }

    #parse(address: string, base?: string): URL | undefined {
        try {
            return new URL(address, base);
        } catch {
            return undefined;
        }
    }
}

interface ResourceLifetimeProvider {
    captureResourceLifetime(): ResourceOperationLifetime;
}

const maximumRendererResourceBytes = 16 * 1024 * 1024;

async function readRendererResourceBytes(
    response: Response,
    signal: AbortSignal,
    isCurrent: () => boolean,
): Promise<Uint8Array | undefined> {
    const reader = response.body?.getReader();
    if (!reader) return signal.aborted || !isCurrent() ? undefined : new Uint8Array();
    const chunks: Uint8Array[] = [];
    let byteLength = 0;
    let cancellationRequested = false;
    const cancelReader = () => {
        if (cancellationRequested) return;
        cancellationRequested = true;
        try {
            void reader.cancel().catch(() => {});
        } catch {
            // Cancellation is best-effort when a stream has already failed.
        }
    };
    const aborted = Symbol("aborted");
    let onAbort: (() => void) | undefined;
    const abortPromise = new Promise<typeof aborted>((resolve) => {
        onAbort = () => {
            cancelReader();
            resolve(aborted);
        };
        if (signal.aborted) onAbort();
        else signal.addEventListener("abort", onAbort, {once: true});
    });
    try {
        while (true) {
            if (!isCurrent()) {
                cancelReader();
                return undefined;
            }
            const next = await Promise.race([reader.read(), abortPromise]);
            if (next === aborted || !isCurrent()) {
                cancelReader();
                return undefined;
            }
            const {done, value} = next;
            if (done) break;
            byteLength += value.byteLength;
            if (byteLength > maximumRendererResourceBytes) {
                cancelReader();
                throw new Error("Resource response exceeds 16 MiB");
            }
            chunks.push(value);
        }
    } finally {
        if (onAbort) signal.removeEventListener("abort", onAbort);
        reader.releaseLock();
    }
    const bytes = new Uint8Array(byteLength);
    let offset = 0;
    for (const chunk of chunks) {
        bytes.set(chunk, offset);
        offset += chunk.byteLength;
    }
    return bytes;
}

function dataURLFromBytes(bytes: Uint8Array, mimeType: string | null): string {
    let binary = "";
    for (let start = 0; start < bytes.length; start += 0x8000) {
        binary += String.fromCharCode(...bytes.subarray(start, start + 0x8000));
    }
    return `data:${mimeType || "application/octet-stream"};base64,${btoa(binary)}`;
}

function isRendererResourceRequest(value: unknown): value is RendererResourceRequest {
    if (!value || typeof value !== "object" || Array.isArray(value)) return false;
    const candidate = value as Record<string, unknown>;
    return typeof candidate.url === "string" && candidate.url.length > 0 &&
        (candidate.responseType === "text" || candidate.responseType === "data-url") &&
        (candidate.mimeType === undefined || typeof candidate.mimeType === "string");
}

/**
 * Captures the receiver work lifetime when a renderer starts. Requests from a
 * disposed renderer cannot borrow permission or transport hooks from later work.
 */
export function createRendererResourceLoader(
    receiver: ResourceLifetimeProvider,
    options: {
        granted: (url: string) => boolean | Promise<boolean>;
        fetch?: (url: string, init: RequestInit) => Promise<Response>;
    },
) {
    if (!options || typeof options.granted !== "function") {
        throw new TypeError("A resource-grant check is required");
    }
    const operations = receiver.captureResourceLifetime();
    const fetchResource = options.fetch ?? ((url, init) => globalThis.fetch(url, init));
    const lifetime = new AbortController();
    let disposed = false;
    const valid = (request: unknown): request is RendererResourceRequest =>
        !disposed && operations.isCurrent() && isRendererResourceRequest(request);
    return {
        authorize: async (request: unknown): Promise<boolean> => {
            if (!valid(request)) return false;
            const authorization = await operations.authorize(request.url, options.granted, lifetime.signal);
            return authorization.value && authorization.isCurrent() && valid(request);
        },
        fetch: async (request: unknown): Promise<string | undefined> => {
            if (!valid(request)) return undefined;
            const result = await operations.read(request.url, options.granted, async (url, signal, isCurrent) => {
                if (!isCurrent()) return undefined;
                const pending = fetchResource(url, {
                    method: "GET",
                    credentials: "omit",
                    cache: "no-store",
                    redirect: "error",
                    referrerPolicy: "no-referrer",
                    signal,
                });
                const response = await pending;
                if (!isCurrent()) return undefined;
                if (response.redirected || (response.status >= 300 && response.status < 400)) {
                    throw new Error("Redirecting resource responses are refused");
                }
                if (!response.ok) {
                    throw new Error(`Resource request failed with status ${response.status}`);
                }
                const contentType = response.headers.get("Content-Type");
                if (request.mimeType && !(contentType === request.mimeType || contentType?.startsWith(`${request.mimeType};`))) {
                    throw new Error("Resource response has an unexpected MIME type");
                }
                const bytes = await readRendererResourceBytes(response, signal, isCurrent);
                if (!bytes || !isCurrent()) return undefined;
                const result = request.responseType === "text"
                    ? new TextDecoder().decode(bytes)
                    : dataURLFromBytes(bytes, contentType);
                return isCurrent() ? {value: result} : undefined;
            }, lifetime.signal);
            return result.isCurrent() && valid(request) ? result.value : undefined;
        },
        /** The renderer clears its cache before calling this hook. */
        invalidate() {},
        dispose() {
            if (disposed) return;
            disposed = true;
            lifetime.abort();
        },
    };
}
