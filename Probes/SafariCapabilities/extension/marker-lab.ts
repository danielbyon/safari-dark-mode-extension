import type { DocumentReader as ResourceReader } from "./resource-loader.ts";
export { fixtureRoles, GrantCalibration, permissionPattern } from "./resource-loader.ts";

export const fixtureOrigins = Object.freeze({
    top: "http://127.0.0.1:56712", frame: "http://localhost:56712",
    resource: "http://127.0.0.1:56713", denied: "http://localhost:56713",
});
export const resourcePaths: readonly string[] = [];

// The background skips absent keys when filtering candidate stage fields. Enable and
// disable failures read errorClass directly, so keep the key with an empty list.
export const candidateLoadTrace = {errorClass: []} as const;

type PublicReader = Pick<ResourceReader, keyof ResourceReader>;

export class DocumentReader implements PublicReader {
    // biome-ignore lint/complexity/noUselessConstructor: The background passes reader options. The marker ignores them.
    constructor(_options: ConstructorParameters<typeof ResourceReader>[0]) {}
    bind(_revision: number): false { return false; }
    invalidate(): void {}
    async read(_id: number, _revision: number, _rawURL: string) {
        return {ok: false, reason: "marker-only"} as const;
    }
}
