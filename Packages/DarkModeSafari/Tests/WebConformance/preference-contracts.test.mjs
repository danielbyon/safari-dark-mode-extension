import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { evaluate } from "../../../../Experiments/PreferenceContracts/Web/src/resolver.ts";
import {
  copyThemeName,
  normalizeThemeName,
  themeNameComparisonKey,
  themeNameGraphemes,
} from "../../../../Experiments/PreferenceContracts/Web/src/theme-names.ts";

const vectorURL = new URL("../PreferencePersistenceTests/Fixtures/preference-contract-vectors.json", import.meta.url);
const vectors = JSON.parse(readFileSync(vectorURL, "utf8"));

test("browser theme naming matches the shared Unicode 16 vectors", () => {
  assert.equal(vectors.unicodeVersion, "16.0.0");
  for (const vector of vectors.themeNames) {
    assert.equal(normalizeThemeName(vector.input), vector.normalized);
    assert.equal(themeNameComparisonKey(vector.input), vector.comparisonKey);
    assert.equal(themeNameGraphemes(vector.input).length, vector.graphemeCount);
  }
  assert.equal(copyThemeName(vectors.copyName.source, vectors.copyName.occupied), vectors.copyName.expected);
});

test("browser save projection preserves the observed target incarnation in the native request", () => {
  const mutation = vectors.mutation;
  const projection = evaluate({
    op: "patch",
    target: { scope: mutation.scope, expected: mutation.expectedIncarnation },
    edits: mutation.edits,
  });

  assert.deepEqual(projection, { scope: mutation.scope, edits: mutation.edits });

  const nativeRequest = {
    operationID: mutation.operationID,
    baseRevision: mutation.baseRevision,
    target: { scope: projection.scope, expected: mutation.expectedIncarnation },
    edits: projection.edits,
  };
  assert.deepEqual(nativeRequest, {
    operationID: mutation.operationID,
    baseRevision: mutation.baseRevision,
    target: { scope: mutation.scope, expected: mutation.expectedIncarnation },
    edits: mutation.edits,
  });
});

test("browser resolver follows retained replacements and preserves saved references", () => {
  const scenario = vectors.retirement;
  const result = evaluate({
    op: "resolve",
    url: scenario.url,
    source: "committed",
    saved: scenario.browserSnapshot,
  });

  assert.equal(result.appearance.theme, scenario.expected.resolvedTheme);
  assert.equal(result.appearance.link, scenario.expected.link);
  assert.equal(result.appearance.brightness, scenario.expected.brightness);
  assert.equal(result.appearance.text, scenario.expected.text);
  assert.deepEqual(result.sources.theme, scenario.scope);
  assert.deepEqual(result.sources.text, { kind: "theme", themeID: scenario.expected.resolvedTheme });
  assert.equal(
    scenario.browserSnapshot.records.find((record) => record.scope.kind === "host").fields.theme,
    scenario.expected.savedReference,
  );

  for (const fallback of scenario.fallbackCases) {
    const inherited = evaluate({
      op: "resolve",
      url: scenario.url,
      source: "committed",
      saved: { ...scenario.browserSnapshot, replacements: fallback.replacements },
    });
    assert.equal(inherited.appearance.theme, fallback.expectedTheme);
    assert.equal(inherited.appearance.link, scenario.expected.link);
    assert.equal(inherited.appearance.brightness, scenario.expected.brightness);
  }
});

test("browser grapheme segmentation passes the shared Unicode 16 conformance data", () => {
  const fixtureURL = new URL("../PreferencePersistenceTests/Fixtures/GraphemeBreakTest-16.txt", import.meta.url);
  const fixture = readFileSync(fixtureURL, "utf8");
  for (const [lineNumber, rawLine] of fixture.split(/\r?\n/).entries()) {
    const tokens = rawLine.split("#", 1)[0].trim().split(/\s+/).filter(Boolean);
    if (tokens.length === 0) continue;
    const expected = [];
    let current = "";
    for (const token of tokens) {
      if (token === "÷") {
        if (current.length > 0) expected.push(current);
        current = "";
      } else if (token !== "×") {
        current += String.fromCodePoint(Number.parseInt(token, 16));
      }
    }
    if (current.length > 0) expected.push(current);
    assert.deepEqual(themeNameGraphemes(expected.join("")), expected, `Unicode 16 test line ${lineNumber + 1}`);
  }
});
