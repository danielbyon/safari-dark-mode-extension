import caseFoldData from "../../Sources/PreferenceStore/Resources/unicode-case-fold-16.json" with { type: "json" };
import graphemeData from "../../Sources/PreferenceStore/Resources/unicode-grapheme-16.json" with { type: "json" };

export const MAX_THEME_NAME_GRAPHEMES = 64;
const UNICODE_VERSION = "16.0.0";

if (caseFoldData.unicodeVersion !== UNICODE_VERSION) {
    throw new Error("The bundled Unicode case-fold table has the wrong version");
}

if (graphemeData.unicodeVersion !== UNICODE_VERSION) {
    throw new Error("The bundled Unicode grapheme table has the wrong version");
}

const caseFoldMappings = new Map(
    Object.entries(caseFoldData.mappings).map(([codePoint, folded]) => [Number.parseInt(codePoint, 16), folded]),
);

type PropertyRange = { start: number; end: number; value: string };
type CodePointRange = { start: number; end: number };

const graphemeBreakRanges: PropertyRange[] = graphemeData.graphemeBreakRanges;
const extendedPictographicRanges: CodePointRange[] = graphemeData.extendedPictographicRanges;
const indicConjunctBreakRanges: PropertyRange[] = graphemeData.indicConjunctBreakRanges;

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

function propertyValue(codePoint: number, ranges: readonly PropertyRange[]): string | undefined {
    let lowerBound = 0;
    let upperBound = ranges.length;
    while (lowerBound < upperBound) {
        const middle = Math.floor((lowerBound + upperBound) / 2);
        const range = ranges[middle];
        if (codePoint < range.start) upperBound = middle;
        else if (codePoint > range.end) lowerBound = middle + 1;
        else return range.value;
    }
    return undefined;
}

function contains(codePoint: number, ranges: readonly CodePointRange[]): boolean {
    let lowerBound = 0;
    let upperBound = ranges.length;
    while (lowerBound < upperBound) {
        const middle = Math.floor((lowerBound + upperBound) / 2);
        const range = ranges[middle];
        if (codePoint < range.start) upperBound = middle;
        else if (codePoint > range.end) lowerBound = middle + 1;
        else return true;
    }
    return false;
}

function graphemeBreak(value: string): string {
    return propertyValue(scalarCodePoint(value), graphemeBreakRanges) ?? "Other";
}

function indicConjunctBreak(value: string): string | undefined {
    return propertyValue(scalarCodePoint(value), indicConjunctBreakRanges);
}

function joinsIndicConjunct(scalars: string[], boundary: number): boolean {
    let cursor = boundary - 1;
    let hasLinker = false;
    while (cursor >= 0) {
        const property = indicConjunctBreak(scalars[cursor]);
        if (property === "Extend") cursor -= 1;
        else if (property === "Linker") {
            hasLinker = true;
            cursor -= 1;
        } else if (property === "Consonant") return hasLinker;
        else return false;
    }
    return false;
}

function followsExtendedPictographic(scalars: string[], boundary: number): boolean {
    let cursor = boundary - 1;
    while (cursor >= 0 && graphemeBreak(scalars[cursor]) === "Extend") cursor -= 1;
    return cursor >= 0 && contains(scalarCodePoint(scalars[cursor]), extendedPictographicRanges);
}

function precedingRegionalIndicatorCount(scalars: string[], boundary: number): number {
    let cursor = boundary - 1;
    let count = 0;
    while (cursor >= 0 && graphemeBreak(scalars[cursor]) === "Regional_Indicator") {
        count += 1;
        cursor -= 1;
    }
    return count;
}

function shouldBreak(scalars: string[], boundary: number): boolean {
    const previous = graphemeBreak(scalars[boundary - 1]);
    const current = graphemeBreak(scalars[boundary]);
    if (previous === "CR" && current === "LF") return false;
    if (["Control", "CR", "LF"].includes(previous) || ["Control", "CR", "LF"].includes(current)) return true;
    if (previous === "L" && ["L", "V", "LV", "LVT"].includes(current)) return false;
    if (["LV", "V"].includes(previous) && ["V", "T"].includes(current)) return false;
    if (["LVT", "T"].includes(previous) && current === "T") return false;
    if (["Extend", "ZWJ"].includes(current)) return false;
    if (current === "SpacingMark") return false;
    if (previous === "Prepend") return false;
    if (indicConjunctBreak(scalars[boundary]) === "Consonant" && joinsIndicConjunct(scalars, boundary)) return false;
    if (
        contains(scalarCodePoint(scalars[boundary]), extendedPictographicRanges) &&
        previous === "ZWJ" &&
        followsExtendedPictographic(scalars, boundary - 1)
    ) {
        return false;
    }
    if (
        previous === "Regional_Indicator" &&
        current === "Regional_Indicator" &&
        precedingRegionalIndicatorCount(scalars, boundary) % 2 === 1
    ) {
        return false;
    }
    return true;
}

/** Applies Unicode 16.0 extended grapheme boundaries to theme names. */
export function themeNameGraphemes(value: string): string[] {
    const scalars = Array.from(value);
    if (scalars.length === 0) return [];

    const clusters: string[] = [];
    let clusterStart = 0;
    for (let boundary = 1; boundary <= scalars.length; boundary += 1) {
        if (boundary === scalars.length || shouldBreak(scalars, boundary)) {
            clusters.push(scalars.slice(clusterStart, boundary).join(""));
            clusterStart = boundary;
        }
    }
    return clusters;
}

export function normalizeThemeName(input: string): string | null {
    if (Array.from(input).some((scalar) => isControl(scalarCodePoint(scalar)))) return null;

    const normalized = trimUnicodeWhitespace(input).normalize("NFC");
    if (
        normalized.length === 0 ||
        themeNameGraphemes(normalized).length > MAX_THEME_NAME_GRAPHEMES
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
    const bounded = themeNameGraphemes(trimUnicodeWhitespace(safe)).slice(0, MAX_THEME_NAME_GRAPHEMES).join("");
    return normalizeThemeName(bounded) ?? "Custom Theme";
}

export function copyThemeName(sourceName: string, occupiedNames: string[]): string {
    const source = normalizeThemeName(sourceName) ?? "Custom Theme";
    const occupied = new Set(occupiedNames.map(themeNameComparisonKey));
    for (let suffixNumber = 1; ; suffixNumber += 1) {
        const suffix = suffixNumber === 1 ? " Copy" : ` Copy ${suffixNumber}`;
        const prefixLength = Math.max(0, MAX_THEME_NAME_GRAPHEMES - themeNameGraphemes(suffix).length);
        const prefix = trimUnicodeWhitespace(themeNameGraphemes(source).slice(0, prefixLength).join(""));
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
