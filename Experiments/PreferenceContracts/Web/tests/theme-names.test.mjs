import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import {
    copyThemeName,
    normalizeThemeName,
    resolveThemeDisplayNames,
    themeNameGraphemes,
    themeNameComparisonKey,
} from "../src/theme-names.ts";

test("pins extended grapheme counting to Unicode 16", () => {
    const postUnicode16Sequence = `a${String.fromCodePoint(0x1acf)}b`;

    assert.equal(themeNameGraphemes(postUnicode16Sequence).length, 3);
    assert.equal(normalizeThemeName(postUnicode16Sequence.repeat(22)), null);

    const copy = copyThemeName(postUnicode16Sequence.repeat(21), []);
    assert.equal(themeNameGraphemes(copy).length, 64);
});

test("matches Unicode 16 extended grapheme break conformance data", () => {
    const fixtureURL = new URL("../../Tests/PreferenceStoreTests/Fixtures/GraphemeBreakTest-16.txt", import.meta.url);
    const fixture = readFileSync(fixtureURL, "utf8");

    for (const [lineNumber, rawLine] of fixture.split(/\r?\n/).entries()) {
        const tokens = rawLine.split("#", 1)[0].trim().split(/\s+/).filter(Boolean);
        if (tokens.length === 0) continue;

        const expectedClusters = [];
        let current = "";
        for (const token of tokens) {
            if (token === "÷") {
                if (current.length > 0) {
                    expectedClusters.push(current);
                    current = "";
                }
            } else if (token !== "×") {
                current += String.fromCodePoint(Number.parseInt(token, 16));
            }
        }
        if (current.length > 0) expectedClusters.push(current);

        assert.deepEqual(themeNameGraphemes(expectedClusters.join("")), expectedClusters, `Unicode 16 test line ${lineNumber + 1}`);
    }
});

test("normalizes Unicode whitespace and counts extended grapheme clusters", () => {
    assert.equal(normalizeThemeName("\u00a0 Cafe\u0301 \u2003"), "Café");
    assert.equal(normalizeThemeName("bad\u0000name"), null);
    assert.equal(normalizeThemeName("\tname\n"), null);
    assert.equal(normalizeThemeName("\u0085name\u009f"), null);
    assert.equal(normalizeThemeName("a".repeat(65)), null);
    assert.equal(normalizeThemeName("👩‍👩‍👧‍👦".repeat(64))?.length > 0, true);
    assert.equal(normalizeThemeName("👩‍👩‍👧‍👦".repeat(65)), null);
});

test("uses the shared locale-independent full Unicode case-fold table", () => {
    assert.equal(themeNameComparisonKey("Straße"), themeNameComparisonKey("STRASSE"));
    assert.equal(themeNameComparisonKey("Σ"), themeNameComparisonKey("ς"));
    assert.notEqual(themeNameComparisonKey("i"), themeNameComparisonKey("ı"));
});

test("resolves cross-group suffix collisions in stable ID order", () => {
    const longName = "a".repeat(64);
    const reservedCopy = `${"a".repeat(59)} Copy`;
    const names = resolveThemeDisplayNames([
        { themeID: "a-winner", requestedName: "A".repeat(64) },
        { themeID: "b-loser", requestedName: longName },
        { themeID: "c-reserved", requestedName: reservedCopy },
    ]);
    const byID = new Map(names.map(({ themeID, displayName }) => [themeID, displayName]));

    assert.equal(byID.get("a-winner"), "A".repeat(64));
    assert.equal(byID.get("b-loser"), `${"a".repeat(57)} Copy 2`);
    assert.equal(byID.get("c-reserved"), reservedCopy);
    assert.equal(new Set(names.map(({ displayName }) => displayName)).size, 3);
});

test("duplicate names use Copy and numbered suffixes without splitting graphemes", () => {
    assert.equal(copyThemeName("Ocean", ["Ocean Copy"]), "Ocean Copy 2");
    const copy = copyThemeName("👩‍👩‍👧‍👦".repeat(64), []);
    assert.equal(Array.from(new Intl.Segmenter("und", { granularity: "grapheme" }).segment(copy)).length, 64);
    assert.equal(copy.endsWith(" Copy"), true);
});

test("numbered Copy suffix length reduces the available prefix", () => {
    const occupied = [`${"a".repeat(59)} Copy`];
    for (let number = 2; number <= 9; number += 1) {
        const suffix = ` Copy ${number}`;
        occupied.push(`${"a".repeat(64 - suffix.length)}${suffix}`);
    }

    const copy = copyThemeName("a".repeat(64), occupied);
    assert.equal(copy, `${"a".repeat(56)} Copy 10`);
    assert.equal(Array.from(new Intl.Segmenter("und", { granularity: "grapheme" }).segment(copy)).length, 64);
});
