import caseFoldData from "../../Sources/PreferenceStore/Resources/unicode-case-fold-16.json" with { type: "json" };

export const MAX_THEME_NAME_GRAPHEMES = 64;
const UNICODE_VERSION = "16.0.0";

if (caseFoldData.unicodeVersion !== UNICODE_VERSION) {
    throw new Error("The bundled Unicode case-fold table has the wrong version");
}

const caseFoldMappings = new Map(
    Object.entries(caseFoldData.mappings).map(([codePoint, folded]) => [Number.parseInt(codePoint, 16), folded]),
);
const graphemeSegmenter = new Intl.Segmenter("und", { granularity: "grapheme" });

function isWhitespace(codePoint: number): boolean {
    return (
        (codePoint >= 0x0009 && codePoint <= 0x000d) ||
        codePoint === 0x0020 ||
        codePoint === 0x0085 ||
        codePoint === 0x00a0 ||
        codePoint === 0x1680 ||
        (codePoint >= 0x2000 && codePoint <= 0x200a) ||
        codePoint === 0x2028 ||
        codePoint === 0x2029 ||
        codePoint === 0x202f ||
        codePoint === 0x205f ||
        codePoint === 0x3000
    );
}

function isControl(codePoint: number): boolean {
    return (codePoint >= 0x00 && codePoint <= 0x1f) || (codePoint >= 0x7f && codePoint <= 0x9f);
}

function scalarCodePoint(scalar: string): number {
    const codePoint = scalar.codePointAt(0);
    if (codePoint === undefined) throw new Error("Expected a non-empty Unicode scalar");
    return codePoint;
}

function trimUnicodeWhitespace(value: string): string {
    const scalars = Array.from(value);
    let start = 0;
    let end = scalars.length;
    while (start < end && isWhitespace(scalarCodePoint(scalars[start]))) start += 1;
    while (end > start && isWhitespace(scalarCodePoint(scalars[end - 1]))) end -= 1;
    return scalars.slice(start, end).join("");
}

function graphemes(value: string): string[] {
    return Array.from(graphemeSegmenter.segment(value), (segment) => segment.segment);
}

export function normalizeThemeName(input: string): string | null {
    const normalized = trimUnicodeWhitespace(input).normalize("NFC");
    if (
        normalized.length === 0 ||
        Array.from(normalized).some((scalar) => isControl(scalarCodePoint(scalar))) ||
        graphemes(normalized).length > MAX_THEME_NAME_GRAPHEMES
    ) {
        return null;
    }
    return normalized;
}

export function themeNameComparisonKey(input: string): string {
    const normalized = normalizeThemeName(input) ?? input.normalize("NFC");
    const folded = Array.from(normalized, (scalar) => {
        const codePoint = scalarCodePoint(scalar);
        return caseFoldMappings.get(codePoint) ?? scalar;
    }).join("");
    return folded.normalize("NFC");
}

export function legacyThemeDisplayName(themeID: string): string {
    const safe = Array.from(themeID, (scalar) => {
        return isControl(scalarCodePoint(scalar)) ? " " : scalar;
    }).join("");
    const bounded = graphemes(trimUnicodeWhitespace(safe)).slice(0, MAX_THEME_NAME_GRAPHEMES).join("");
    return normalizeThemeName(bounded) ?? "Custom Theme";
}

export function copyThemeName(sourceName: string, occupiedNames: string[]): string {
    const source = normalizeThemeName(sourceName) ?? "Custom Theme";
    const occupied = new Set(occupiedNames.map(themeNameComparisonKey));
    for (let suffixNumber = 1; ; suffixNumber += 1) {
        const suffix = suffixNumber === 1 ? " Copy" : ` Copy ${suffixNumber}`;
        const prefixLength = Math.max(0, MAX_THEME_NAME_GRAPHEMES - graphemes(suffix).length);
        const prefix = trimUnicodeWhitespace(graphemes(source).slice(0, prefixLength).join(""));
        const candidate = normalizeThemeName(prefix + suffix) ?? suffix.trim();
        const key = themeNameComparisonKey(candidate);
        if (!occupied.has(key)) return candidate;
        occupied.add(key);
    }
}

export interface ThemeNameRecord {
    themeID: string;
    requestedName: string;
}

export interface ThemeDisplayName {
    themeID: string;
    displayName: string;
}

function compareUTF8(left: string, right: string): number {
    const encoder = new TextEncoder();
    const a = encoder.encode(left);
    const b = encoder.encode(right);
    const count = Math.min(a.length, b.length);
    for (let index = 0; index < count; index += 1) {
        if (a[index] !== b[index]) return a[index] - b[index];
    }
    return a.length - b.length;
}

export function resolveThemeDisplayNames(records: ThemeNameRecord[]): ThemeDisplayName[] {
    const sorted = records
        .map(({ themeID, requestedName }) => ({
            themeID,
            requestedName: normalizeThemeName(requestedName) ?? legacyThemeDisplayName(themeID),
        }))
        .sort((left, right) => compareUTF8(left.themeID, right.themeID));
    const groups = new Map<string, typeof sorted>();
    for (const record of sorted) {
        const key = themeNameComparisonKey(record.requestedName);
        const group = groups.get(key) ?? [];
        group.push(record);
        groups.set(key, group);
    }

    const winners = new Set(Array.from(groups.values(), (group) => group[0].themeID));
    const occupied = new Set(sorted.map(({ requestedName }) => themeNameComparisonKey(requestedName)));
    const assigned = new Map<string, string>();
    for (const { themeID, requestedName } of sorted) {
        if (winners.has(themeID)) assigned.set(themeID, requestedName);
    }
    for (const { themeID, requestedName } of sorted) {
        if (winners.has(themeID)) continue;
        const name = copyThemeName(requestedName, Array.from(occupied));
        assigned.set(themeID, name);
        occupied.add(themeNameComparisonKey(name));
    }

    return sorted.map(({ themeID }) => {
        const displayName = assigned.get(themeID);
        if (displayName === undefined) throw new Error("Every theme must receive a display name");
        return { themeID, displayName };
    });
}
