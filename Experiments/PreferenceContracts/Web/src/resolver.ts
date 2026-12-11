import { addressOf, currentPSL, identity, isRecord, isThemeID, matches, migrate, PreferenceError, type Scope, storedScope } from "./identity.ts";

type Activation = "on" | "off" | "follow-system" | "schedule";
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
type Values = AppearanceValues & { theme: string; activation: Activation; useMyTheme: boolean; paused: boolean };
type Field = keyof Values;
type Edits = { [K in Field]?: Values[K] | null };
type Layer = { scope: Scope; fields: Partial<Values> };
type ThemeDraft = { scope: Extract<Scope, { kind: "theme" }>; edits: Edits };
type ColorField = "background" | "text" | "link";
type ColorCandidate = { value: string; source: Scope };
type NumericField = "brightness" | "contrast" | "saturation" | "warmth" | "imageDimming";
type NumericCandidate = { value: number; source: Scope };
const numericRanges: Record<NumericField, readonly [number, number]> = {
    brightness: [0, 200],
    contrast: [0, 200],
    saturation: [0, 200],
    warmth: [0, 100],
    imageDimming: [0, 100],
};

const globalScope: Scope = { kind: "global" };
const deviceScope: Scope = { kind: "device" };
const graphite: AppearanceValues = Object.freeze({
    mode: "adaptive", background: "#202124", text: "#e8eaed", link: "#90bfff",
    brightness: 100, contrast: 100, saturation: 100, warmth: 0, imageDimming: 0
});
const builtIns = new Map<string, AppearanceValues>([
    ["graphite", graphite],
    ["ocean", Object.freeze({ ...graphite, mode: "palette", background: "#102030", text: "#e0f4ff", link: "#62d2ed" })]
]);
const appearanceFields = Object.keys(graphite) as (keyof AppearanceValues)[];

function isAppearance(field: string): boolean {
    return field === "theme" || Object.hasOwn(graphite, field);
}

function ownsField(scope: Scope, field: string): boolean {
    switch (scope.kind) {
        case "device": return field === "activation" || field === "paused";
        case "global": return isAppearance(field);
        case "theme": return Object.hasOwn(graphite, field);
        default: return isAppearance(field) || field === "activation" || field === "useMyTheme";
    }
}

function acceptsValue(scope: Scope, field: string, value: unknown): boolean {
    switch (field) {
        case "mode": return value === "adaptive" || value === "palette";
        case "activation": return value === "on" || value === "off" || value === "follow-system" ||
            (scope.kind === "device" && value === "schedule");
        case "theme": return isThemeID(value);
        case "link":
        case "text":
        case "background": return typeof value === "string" && value.trim().length > 0;
        case "useMyTheme":
        case "paused": return typeof value === "boolean";
        default: return typeof value === "number" && Number.isFinite(value);
    }
}

function validateFields(scope: Scope, value: unknown, editing: boolean): void {
    if (scope.kind === "theme" && builtIns.has(scope.themeID)) throw new PreferenceError("immutable-built-in");
    if (!isRecord(value) || (editing && Object.keys(value).length === 0)) throw new PreferenceError("invalid-fields");
    for (const [field, val] of Object.entries(value)) {
        if (!ownsField(scope, field)) throw new PreferenceError("invalid-fields");
        if (editing && val === null) continue;
        if (!acceptsValue(scope, field, val)) throw new PreferenceError("invalid-fields");
    }
}

/** Project the controller's admitted destination and field edits. The native service owns
 * the operation ID, conflict precondition and write. A preview scope cannot redirect a save. */
function fieldPatch(target: unknown, edits: unknown) {
    const candidate = isRecord(target) ? target.scope : undefined;
    const scope = storedScope(candidate);
    if (!isRecord(candidate) || Object.entries(scope).some(([key, value]) => candidate[key] !== value)) {
        throw new PreferenceError("noncanonical-target");
    }
    validateFields(scope, edits, true);
    return { scope, edits: { ...edits as Edits } };
}

type Quarantined = { index: number; reason: string };
type SnapshotSource = "committed" | "imported";
type Saved = {
    revision: number;
    layers: Layer[];
    replacements: Map<string, string | null>;
    quarantined: Quarantined[];
};

/** Check stored scope shape and theme IDs before applying legacy URL quarantine rules. */
function hasStoredScopeShape(value: unknown): value is Record<string, unknown> {
    if (!isRecord(value)) return false;
    const hasExactly = (...keys: string[]) => {
        const actual = Object.keys(value);
        return actual.length === keys.length && keys.every(key => Object.hasOwn(value, key));
    };
    switch (value.kind) {
        case "global":
        case "device": return hasExactly("kind");
        case "theme": return hasExactly("kind", "themeID") && isThemeID(value.themeID);
        case "domain": return hasExactly("kind", "host", "psl") &&
            typeof value.host === "string" && typeof value.psl === "string";
        case "host": return hasExactly("kind", "host") && typeof value.host === "string";
        case "section":
        case "page": return hasExactly("kind", "host", "path") &&
            typeof value.host === "string" && typeof value.path === "string";
        default: return false;
    }
}

/** Invalid committed fields and theme IDs invalidate the snapshot. Unsafe URL keys stay quarantined. */
function readSaved(value: unknown, source: SnapshotSource): Saved {
    if (!isRecord(value) || typeof value.revision !== "number" || !Number.isSafeInteger(value.revision) ||
        value.revision < 0 || !Array.isArray(value.records)) throw new PreferenceError("invalid-snapshot");

    const replacements = new Map<string, string | null>();
    if (value.replacements !== undefined) {
        if (Array.isArray(value.replacements)) {
            for (const entry of value.replacements) {
                if (!isRecord(entry) || !isThemeID(entry.retiredID) ||
                    (entry.replacement !== null && !isThemeID(entry.replacement))) {
                    throw new PreferenceError("invalid-snapshot");
                }
                replacements.set(entry.retiredID, entry.replacement);
            }
        } else if (isRecord(value.replacements)) {
            for (const [deleted, chosen] of Object.entries(value.replacements)) {
                if (!isThemeID(deleted) || (chosen !== null && !isThemeID(chosen))) throw new PreferenceError("invalid-snapshot");
                replacements.set(deleted, chosen);
            }
        } else {
            throw new PreferenceError("invalid-snapshot");
        }
    }

    const owners = new Map<string, { layer: Layer; indices: number[]; hasExplicitOff: boolean }>();
    const quarantined: Quarantined[] = [];
    const retain = (layer: Layer, index: number) => {
        const key = JSON.stringify(layer.scope);
        const existing = owners.get(key);
        if (existing) {
            existing.indices.push(index);
            existing.hasExplicitOff ||= layer.fields.activation === "off";
        } else {
            owners.set(key, { layer, indices: [index], hasExplicitOff: layer.fields.activation === "off" });
        }
    };
    for (const [index, row] of value.records.entries()) {
        if (!isRecord(row)) {
            if (source === "committed") throw new PreferenceError("invalid-snapshot");
            quarantined.push({ index, reason: "invalid-scope" });
            continue;
        }
        if (!hasStoredScopeShape(row.scope)) {
            if (source === "committed") throw new PreferenceError("invalid-snapshot");
            quarantined.push({ index, reason: "invalid-scope" });
            continue;
        }
        let scope: Scope;
        try {
            scope = storedScope(row.scope);
        } catch (error) {
            if (!(error instanceof PreferenceError)) throw error;
            // URL identities that cannot be migrated safely stay out of matching and rendering.
            quarantined.push({ index, reason: error.message });
            continue;
        }
        try {
            validateFields(scope, row.fields, false);
            retain({ scope, fields: row.fields as Partial<Values> }, index);
        } catch (error) {
            if (!(error instanceof PreferenceError)) throw error;
            if (source === "committed") throw new PreferenceError("invalid-snapshot");
            // A quarantined imported row may still contain the user's explicit request to stay off.
            if (isRecord(row.fields) && row.fields.activation === "off")
                retain({ scope, fields: { activation: "off" } }, index);
            quarantined.push({ index, reason: error.message });
        }
    }
    const layers: Layer[] = [];
    for (const { layer, indices, hasExplicitOff } of owners.values()) {
        if (indices.length === 1) layers.push(layer);
        else {
            if (hasExplicitOff) layers.push({ scope: layer.scope, fields: { activation: "off" } });
            for (const index of indices) quarantined.push({ index, reason: "duplicate-scope" });
        }
    }
    return { revision: value.revision, layers, replacements, quarantined: quarantined.sort((a, b) => a.index - b.index) };
}

const precedence = { device: 0, global: 1, domain: 2, host: 3, section: 4, page: 5, theme: 0 };

function byScope(a: Layer, b: Layer): number {
    if (a.scope.kind === "section" && b.scope.kind === "section") return a.scope.path.length - b.scope.path.length;
    return precedence[a.scope.kind] - precedence[b.scope.kind];
}

/** Follow the deletion record even if a stale copy still supplies fields for the deleted theme.
 * A broken chain gives the next broader selection a chance to supply the base. */
function liveTheme(reference: string, replacements: Saved["replacements"], custom: Map<string, Layer>): string | undefined {
    const seen = new Set<string>();
    let id: string | null | undefined = reference;
    while (id && !seen.has(id)) {
        if (builtIns.has(id)) return id;
        if (!replacements.has(id)) return custom.has(id) ? id : undefined;
        seen.add(id);
        id = replacements.get(id);
    }
    return undefined;
}

function applyDraft(layers: Layer[], address: ReturnType<typeof addressOf>, draft: unknown): ThemeDraft | undefined {
    if (draft === null || draft === undefined) return;
    if (!isRecord(draft)) throw new PreferenceError("invalid-fields");
    const { scope, edits } = fieldPatch(draft, draft.edits);
    if (scope.kind === "theme") return { scope, edits };
    if (scope.kind === "device" || !Object.keys(edits).every(isAppearance)) throw new PreferenceError("invalid-fields");
    if (!matches(scope, address)) throw new PreferenceError("unrelated-scope");

    const key = JSON.stringify(scope);
    const index = layers.findIndex(layer => JSON.stringify(layer.scope) === key);
    const fields = { ...layers[index]?.fields, ...edits };
    for (const field of Object.keys(edits) as Field[]) if (fields[field] === null) delete fields[field];
    const layer = { scope, fields: fields as Partial<Values> };
    if (index < 0) layers.push(layer);
    else layers[index] = layer;
    return undefined;
}

const reach = {
    global: "all-websites", domain: "domain-and-subdomains", host: "this-host", section: "this-section", page: "this-page",
    device: "this-device", theme: "users-of-this-theme"
} as const;

/** Select the reusable theme, then resolve each field over the matching scopes. A recovery
 * query also returns the broader values that removing the current owner would uncover. */
function resolve(input: Record<string, unknown>) {
    const address = addressOf(input.url);
    const source = input.source === undefined ? "imported" : input.source;
    if (source !== "committed" && source !== "imported") throw new PreferenceError("invalid-snapshot");
    const saved = readSaved(input.saved, source);
    const custom = new Map<string, Layer>();
    for (const entry of saved.layers) if (entry.scope.kind === "theme") custom.set(entry.scope.themeID, entry);
    const layers = saved.layers.filter(layer => matches(layer.scope, address));
    // Recovery names the saved owners. A hypothetical removal still needs an explicit save.
    const themeDraft = input.op === "resolve" || input.op === "render"
        ? applyDraft(layers, address, input.draft)
        : undefined;
    layers.sort(byScope);

    let selected = "graphite";
    let activation: Activation = "follow-system";
    let useMyTheme = false;
    const sources: Record<string, Scope> = { theme: globalScope, activation: deviceScope, useMyTheme: globalScope };
    for (const { scope, fields } of layers) {
        const theme = fields.theme && liveTheme(fields.theme, saved.replacements, custom);
        if (theme) {
            selected = theme;
            sources.theme = scope;
        }
        if (fields.activation !== undefined) {
            activation = fields.activation;
            sources.activation = scope;
        }
        if (fields.useMyTheme !== undefined) {
            useMyTheme = fields.useMyTheme;
            sources.useMyTheme = scope;
        }
    }

    let customBase = custom.get(selected)?.fields;
    if (themeDraft) {
        const draftThemeID = themeDraft.scope.themeID;
        const draftTheme = draftThemeID === undefined ? undefined : custom.get(draftThemeID);
        if (draftThemeID === undefined || draftTheme === undefined) {
            throw new PreferenceError("unrelated-scope");
        }
        selected = draftThemeID;
        const editedBase: Record<string, unknown> = { ...draftTheme.fields };
        for (const [field, value] of Object.entries(themeDraft.edits)) {
            if (value === null) delete editedBase[field];
            else editedBase[field] = value;
        }
        customBase = editedBase as Partial<Values>;
    }
    const builtIn = builtIns.get(selected) ?? graphite;
    const baseID = builtIns.has(selected) ? selected : "graphite";
    const appearance: Record<string, string | number> = { theme: selected };
    const overrides = [];
    const colorCandidates: Partial<Record<ColorField, ColorCandidate[]>> = {};
    const numericCandidates: Partial<Record<NumericField, NumericCandidate[]>> = {};
    for (const field of appearanceFields) {
        const themeValue = customBase?.[field] ?? builtIn[field];
        const baseScope: Scope = { kind: "theme", themeID: customBase?.[field] === undefined ? baseID : selected };
        const owners = [];
        for (const layer of layers) {
            const value = layer.fields[field];
            if (value !== undefined) owners.push({ scope: layer.scope, value, affects: reach[layer.scope.kind] });
        }
        owners.reverse();
        appearance[field] = owners[0]?.value ?? themeValue;
        sources[field] = owners[0]?.scope ?? baseScope;
        if (field === "background" || field === "text" || field === "link") {
            const candidates: ColorCandidate[] = [];
            const append = (value: string, source: Scope) => {
                if (!candidates.some(candidate => candidate.value === value && JSON.stringify(candidate.source) === JSON.stringify(source))) {
                    candidates.push({ value, source });
                }
            };
            if (typeof owners[0]?.value === "string") append(owners[0].value, owners[0].scope);
            if (typeof themeValue === "string") append(themeValue, baseScope);
            const builtInColor = graphite[field];
            if (typeof builtInColor === "string") append(builtInColor, { kind: "theme", themeID: "graphite" });
            colorCandidates[field] = candidates;
        }
        if (Object.hasOwn(numericRanges, field)) {
            const candidates: NumericCandidate[] = [];
            const append = (value: unknown, source: Scope) => {
                if (typeof value !== "number" || !Number.isFinite(value)) return;
                if (!candidates.some((candidate) => candidate.value === value &&
                    JSON.stringify(candidate.source) === JSON.stringify(source))) {
                    candidates.push({value, source});
                }
            };
            if (owners.length) append(owners[0].value, owners[0].scope);
            append(themeValue, baseScope);
            append(graphite[field as NumericField], {kind: "theme", themeID: "graphite"});
            numericCandidates[field as NumericField] = candidates;
        }
        if (owners.length) overrides.push({ field, owners, themeValue });
    }
    if (input.op === "recovery") return { theme: selected, unmodifiedBuiltIn: builtIns.has(selected) && overrides.length === 0, overrides };
    const result = { revision: saved.revision, appearance, activation, useMyTheme, sources, quarantined: saved.quarantined };
    return input.op === "render" ? { ...result, colorCandidates, numericCandidates } : result;
}

/** Return only canonical scopes that could match this URL, including every section prefix. */
function matchingScopes(address: ReturnType<typeof addressOf>): Scope[] {
    const scopes: Scope[] = [];
    if (address.domain) scopes.push({ kind: "domain", host: address.domain, psl: currentPSL });
    scopes.push({ kind: "host", host: address.host });

    const sections = new Set<string>(["/", address.path]);
    for (let index = 1; index < address.path.length; index++) {
        if (address.path[index] !== "/") continue;
        sections.add(address.path.slice(0, index));
        sections.add(address.path.slice(0, index + 1));
    }
    for (const path of [...sections].sort((a, b) => a.length - b.length)) {
        scopes.push({ kind: "section", host: address.host, path });
    }
    scopes.push({ kind: "page", host: address.host, path: address.path });
    return scopes;
}

/** Evaluate a JSON request against its supplied snapshot. The native sample and the
 * extension pass identical scope keys, field patches and deletion replacements. */
export function evaluate(input: unknown) {
    try {
        if (!isRecord(input)) throw new PreferenceError("unknown-operation");
        switch (input.op) {
            case "identity": return identity(input.kind, addressOf(input.url));
            case "matching-scopes": return matchingScopes(addressOf(input.url));
            case "migrate": return migrate(input.scope);
            case "matches": return matches(storedScope(input.scope), addressOf(input.url));
            case "resolve":
            case "render":
            case "recovery": return resolve(input);
            case "patch": return fieldPatch(input.target, input.edits);
            default: throw new PreferenceError("unknown-operation");
        }
    } catch (error) {
        if (error instanceof PreferenceError) return { error: error.message };
        throw error;
    }
}
