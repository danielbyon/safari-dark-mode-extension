import { exceptions, type ITrie, rules } from "#historical-suffix-rules";
import { parse } from "tldts";
import { parse as parseHistorical } from "tldts-previous";

/** The version on a domain key identifies the PSL used when the user chose its extent. */
export const currentPSL = "tldts-7.6.4";
const historicalPSL = "tldts-6.1.86";

export type Scope =
    | { kind: "global" | "device" }
    | { kind: "theme"; themeID: string }
    | { kind: "domain"; host: string; psl: typeof currentPSL }
    | { kind: "host"; host: string }
    | { kind: "section" | "page"; host: string; path: string };

export class PreferenceError extends Error {}

export function isRecord(value: unknown): value is Record<string, unknown> {
    return value !== null && typeof value === "object" && !Array.isArray(value);
}

export function isThemeID(value: unknown): value is string {
    return typeof value === "string" && value.trim().length > 0 && !value.includes("\0");
}

interface Address {
    host: string;
    path: string;
    domain: string | null;
}

function registrable(host: string, parser: typeof parse | typeof parseHistorical): string | null {
    // The list contains DNS labels. Restore the user's terminal dot on the resulting key.
    const rooted = host.endsWith(".");
    const result = parser(rooted ? host.slice(0, -1) : host, { allowPrivateDomains: true, extractHostname: false });
    if (!result.domain || !(result.isIcann || result.isPrivate)) return null;
    return rooted ? `${result.domain}.` : result.domain;
}

function hasControls(value: string): boolean {
    return Array.from(value).some(char => char.charCodeAt(0) < 32 || char.charCodeAt(0) === 127);
}

function canonicalHost(value: unknown): string {
    if (typeof value !== "string" || !value || /[\s/%@?#\\]/u.test(value) || hasControls(value)) {
        throw new PreferenceError("invalid-host");
    }
    // IDNA accepts these three label separators as equivalent to ASCII ".".
    const labels = value.replace(/[\u3002\uff0e\uff61]/gu, ".");
    const rooted = labels.endsWith(".");
    const name = rooted ? labels.slice(0, -1) : labels;
    if (!name || name.endsWith(".") || (name.includes(":") && (rooted || !/^\[[\da-f:.]+\]$/i.test(name)))) {
        throw new PreferenceError("invalid-host");
    }
    let host: string;
    try {
        host = new URL(`https://${name}/`).hostname;
    } catch {
        throw new PreferenceError("invalid-host");
    }
    if (host.startsWith("[")) return host;
    const label = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/;
    if (host.length > 253 || !host.split(".").every(part => label.test(part))) throw new PreferenceError("invalid-host");
    // Legacy numeric spellings can reinterpret octal, hexadecimal or abbreviated IPv4 addresses.
    if (/^[\d.]+$/.test(host) && name !== host) throw new PreferenceError("invalid-host");
    return rooted ? `${host}.` : host;
}

function hasUnsafePath(path: string): boolean {
    return /[?#\\]/.test(path) || hasControls(path) || /%(?![\da-f]{2})/i.test(path) ||
        path.split("/").some(segment => /^\.{1,2}$/.test(segment.replace(/%2e/gi, ".")));
}

function storedPath(path: unknown): string {
    if (typeof path !== "string" || !path.startsWith("/") || hasUnsafePath(path) ||
        new URL(`https://scope.invalid${path}`).pathname !== path) throw new PreferenceError("invalid-path");
    return path;
}

/** Parse an absolute website address. URL supplies IDNA and UTF-8 serialization. Reject path
 * repairs such as backslash or dot-segment collapse before they can change the user's scope. */
export function addressOf(value: unknown): Address {
    if (typeof value !== "string" || value.trim() !== value || hasControls(value)) throw new PreferenceError("invalid-address");
    const pieces = /^https?:\/\/([^/?#\\]+)([^?#]*)/i.exec(value);
    if (!pieces || hasUnsafePath(pieces[2])) throw new PreferenceError("invalid-address");
    // URL.hostname has already discarded credentials, decoded escapes and rewritten IPv4 aliases.
    // Inspect the supplied authority first. An explicit decimal port shares the same appearance key.
    const authority = /^(\[[\da-f:.]+\]|[^:[\]@%]+)(?::\d+)?$/i.exec(pieces[1]);
    if (!authority) throw new PreferenceError("invalid-address");
    try {
        const url = new URL(value);
        const host = canonicalHost(authority[1]);
        return { host, path: url.pathname, domain: registrable(host, parse) };
    } catch {
        throw new PreferenceError("invalid-address");
    }
}

/** A section starts at the supplied path, including any trailing slash the user selected. */
export function identity(kind: unknown, address: Address): Scope {
    switch (kind) {
        case "domain":
            if (!address.domain) throw new PreferenceError("domain-unavailable");
            return { kind, host: address.domain, psl: currentPSL };
        case "host": return { kind, host: address.host };
        case "section":
        case "page": return { kind, host: address.host, path: address.path };
        default: throw new PreferenceError("invalid-scope");
    }
}

function hasDelegatedDescendants(trie: ITrie, host: string): boolean {
    let node = trie;
    const name = host.endsWith(".") ? host.slice(0, -1) : host;
    for (const label of name.split(".").reverse()) {
        if (!Object.hasOwn(node[1], label)) return false;
        node = node[1][label];
    }
    return Object.keys(node[1]).length > 0;
}

function domainScope(host: string, psl: unknown): Scope {
    if (psl !== currentPSL && psl !== historicalPSL) throw new PreferenceError("unknown-psl");
    const original = psl === historicalPSL ? parseHistorical : parse;
    if (registrable(host, original) !== host) throw new PreferenceError("invalid-domain");
    if (psl === historicalPSL) {
        if (registrable(host, parse) !== host) throw new PreferenceError("boundary-changed");
        // The apex can stay registrable while a delegated tenant below it disappears from the PSL.
        // Quarantine that historical subtree until its boundaries can be compared individually.
        if ([rules, exceptions].some(trie => hasDelegatedDescendants(trie, host))) throw new PreferenceError("historical-subtree");
    }
    return { kind: "domain", host, psl: currentPSL };
}

function onlyKeys(value: Record<string, unknown>, keys: string[]): void {
    if (Object.keys(value).some(key => !keys.includes(key))) throw new PreferenceError("invalid-scope");
}

/** Validate a stored identity before using it for either matching or a write target.
 * Extra components or a repaired path could turn a narrow rule into a broader one. */
export function storedScope(value: unknown): Scope {
    if (!isRecord(value)) throw new PreferenceError("invalid-scope");
    const kind = value.kind;
    switch (kind) {
        case "global":
        case "device":
            onlyKeys(value, ["kind"]);
            return { kind };
        case "theme":
            onlyKeys(value, ["kind", "themeID"]);
            if (!isThemeID(value.themeID)) throw new PreferenceError("invalid-scope");
            return { kind, themeID: value.themeID };
        case "domain":
            onlyKeys(value, ["kind", "host", "psl"]);
            return domainScope(canonicalHost(value.host), value.psl);
        case "host":
            onlyKeys(value, ["kind", "host"]);
            return { kind, host: canonicalHost(value.host) };
        case "section":
        case "page":
            onlyKeys(value, ["kind", "host", "path"]);
            return { kind, host: canonicalHost(value.host), path: storedPath(value.path) };
        default: throw new PreferenceError("invalid-scope");
    }
}

/** A successful migration returns a new key. A quarantined row has no matching identity. */
export function migrate(value: unknown) {
    try {
        const scope = storedScope(value);
        const current = isRecord(value) && Object.entries(scope).every(([key, part]) => value[key] === part);
        return { status: current ? "current" : "migrated", scope };
    } catch (error) {
        if (error instanceof PreferenceError) return { status: "quarantined", reason: error.message };
        throw error;
    }
}

export function matches(scope: Scope, address: Address): boolean {
    switch (scope.kind) {
        case "global":
        case "device": return true;
        case "theme": return false;
        case "domain": return scope.host === address.domain;
        case "host": return scope.host === address.host;
        case "page": return scope.host === address.host && scope.path === address.path;
        case "section": {
            const prefix = scope.path.endsWith("/") ? scope.path : `${scope.path}/`;
            return scope.host === address.host && (address.path === scope.path || address.path.startsWith(prefix));
        }
    }
}
