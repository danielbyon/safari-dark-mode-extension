import { hasExactKeys, isScope, isThemeID, type NativeMessagingRuntime } from "./native-messages.ts";

type Entry = Record<string, unknown>;
export type Evaluate = (input: Entry) => unknown;
const operation = "readCommittedAppearance";

function requireValid(condition: unknown): asserts condition {
    if (!condition) throw new Error("invalid-committed-appearance");
}

function object(value: unknown): value is Entry {
    return !!value && typeof value === "object" && !Array.isArray(value);
}

function exact(value: unknown, keys: string[]): asserts value is Entry {
    requireValid(object(value) && hasExactKeys(value, keys));
}

function scopeKey(scope: unknown): string {
    requireValid(object(scope) && isScope(scope));
    return JSON.stringify(scope, Object.keys(scope).sort());
}

function present(row: Entry) {
    exact(row, ["scope", "state", "incarnation", "fields"]);
    requireValid(row.state === "present" && typeof row.incarnation === "string" &&
        row.incarnation.trim() && object(row.fields));
    requireValid(object(row.scope));
    if (row.scope.kind !== "global" && row.scope.kind !== "device") {
        requireValid(/^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i.test(row.incarnation));
    }
    return {scope: row.scope, incarnation: row.incarnation, fields: row.fields};
}

/** Requests only matching scopes and retains their committed identities for popup drafts. */
export async function readCommittedAppearance(
    runtime: NativeMessagingRuntime, evaluate: Evaluate, url: string, requestID: string,
) {
    const scopes = evaluate({op: "matching-scopes", url});
    requireValid(requestID && Array.isArray(scopes) && scopes.length);
    const expected = new Set([{kind:"global"}, {kind:"device"}, ...scopes].map(scopeKey));
    requireValid(expected.size === scopes.length + 2);
    const reply = await runtime.sendNativeMessage(runtime.id, {version: 1, requestID, operation, scopes});
    exact(reply, ["version", "requestID", "operation", "status", "projection"]);
    requireValid(reply.version === 1 && reply.operation === operation && reply.requestID === requestID &&
        reply.status === "success");
    const projection = reply.projection;
    exact(projection, ["revision", "scopes", "themes", "paused"]);
    const { revision, paused, themes } = projection;
    requireValid(typeof revision === "number" && Number.isSafeInteger(revision) && revision >= 0 &&
        typeof paused === "boolean" && Array.isArray(projection.scopes) && Array.isArray(themes));
    const records: ReturnType<typeof present>[] = [];
    const references: string[] = [];
    for (const entry of projection.scopes) {
        requireValid(object(entry) && object(entry.scope) && expected.delete(scopeKey(entry.scope)));
        const kind = entry.scope.kind;
        if (entry.state === "absent") {
            exact(entry, ["scope", "state"]);
            requireValid(kind !== "global" && kind !== "device");
            continue;
        }
        const record = present(entry);
        if (kind === "global" || kind === "device") requireValid(entry.incarnation === kind);
        if (kind === "device") requireValid((Object.hasOwn(record.fields, "paused") ? record.fields.paused : false) === paused);
        if (typeof record.fields.theme === "string") references.push(record.fields.theme);
        records.push(record);
    }
    requireValid(!expected.size);

    const dependencies = new Map<string, Entry>();
    for (const entry of themes) {
        requireValid(object(entry) && object(entry.scope) && isScope(entry.scope) && entry.scope.kind === "theme");
        const id = entry.scope.themeID;
        requireValid(typeof id === "string" && !dependencies.has(id));
        dependencies.set(id, entry);
    }
    const replacements: {retiredID: string; replacement: string | null}[] = [];
    const consumed = new Set<string>();
    for (let id of references) {
        const chain = new Set<string>();
        while (id !== "graphite" && id !== "ocean") {
            requireValid(!chain.has(id));
            if (consumed.has(id)) break;
            chain.add(id);
            consumed.add(id);
            const entry = dependencies.get(id);
            requireValid(entry);
            if (entry.state === "present") {
                records.push(present(entry));
                break;
            }
            if (entry.state === "inherit") {
                exact(entry, ["scope", "state"]);
                replacements.push({retiredID:id, replacement:null});
                break;
            }
            exact(entry, ["scope", "state", "replacement"]);
            requireValid(entry.state === "replace" && typeof entry.replacement === "string" && isThemeID(entry.replacement));
            replacements.push({retiredID:id, replacement:entry.replacement});
            id = entry.replacement;
        }
    }
    requireValid(consumed.size === dependencies.size);
    const resolved = evaluate({op:"render", source:"committed", url, saved:{revision, records, replacements}});
    requireValid(object(resolved) && resolved.revision === revision && Array.isArray(resolved.quarantined) &&
        !resolved.quarantined.length && !("error" in resolved));
    return {revision, paused, resolved, saved:{revision, records, replacements}};
}
