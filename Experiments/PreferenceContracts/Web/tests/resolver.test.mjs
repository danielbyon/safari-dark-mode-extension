import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { test } from "node:test";
import { runInNewContext } from "node:vm";
import { evaluate as evaluateSource } from "../src/resolver.ts";

const vectors = JSON.parse(readFileSync(new URL("../../Fixtures/resolver-vectors.json", import.meta.url), "utf8"));
const bundle = new URL("../dist/resolver.js", import.meta.url);
const realm = { URL };
const bytes = existsSync(bundle) ? readFileSync(bundle) : null;
if (bytes) runInNewContext(bytes.toString("utf8"), realm);

function evaluate(input) {
    assert.equal(typeof realm.PreferenceResolver?.evaluate, "function", "The offline bundle must install PreferenceResolver.evaluate");
    const output = JSON.parse(JSON.stringify(realm.PreferenceResolver.evaluate(input)));
    assert.deepEqual(output, evaluateSource(input), "The bundle and the native TypeScript entry point must agree");
    return output;
}

for (const { name, input, expected } of vectors) {
    test(name, () => assert.deepEqual(evaluate(input), expected));
}

test("the extension adapter consumes the shared bundle and expectation corpus", context => {
    assert.ok(bytes);
    assert.equal(new Set(vectors.map(vector => vector.name)).size, vectors.length);
    context.diagnostic(`Node resolver sha256=${createHash("sha256").update(bytes).digest("hex")} bytes=${bytes.length} vectors=${vectors.length}`);
});

const url = "https://www.example.com/docs/guides/intro";
const global = { kind: "global" };
const device = { kind: "device" };
const domain = { kind: "domain", host: "example.com", psl: "tldts-7.6.4" };
const host = { kind: "host", host: "www.example.com" };
const docs = { kind: "section", host: host.host, path: "/docs" };
const guides = { ...docs, path: "/docs/guides" };
const page = { kind: "page", host: host.host, path: "/docs/guides/intro" };
const theme = themeID => ({ kind: "theme", themeID });
const record = (scope, fields) => ({ scope, fields });
const snapshot = (...records) => ({ revision: 3, records });
const atPage = (saved, draft) => evaluate({ op: "resolve", saved, url, draft });
const recovery = saved => evaluate({ op: "recovery", saved, url });

test("each matching section contributes its own fields after selecting the theme", () => {
    const records = [
        record(page, { brightness: 80 }), record(guides, { text: "ivory", contrast: 113 }),
        record(host, { theme: "ocean", activation: "on" }), record(docs, { contrast: 108, background: "navy", warmth: 20 }),
        record(domain, { link: "green", saturation: 95, useMyTheme: true }),
        record(global, { theme: "graphite", mode: "adaptive", imageDimming: 15 }),
        record(device, { activation: "schedule" })
    ];
    const value = atPage(snapshot(...records));
    assert.deepEqual(value.appearance, { theme: "ocean", link: "green", background: "navy", text: "ivory", mode: "adaptive",
        brightness: 80, contrast: 113, saturation: 95, warmth: 20, imageDimming: 15 });
    assert.deepEqual(value.sources, { theme: host, brightness: page, text: guides, contrast: guides, background: docs, warmth: docs,
        link: domain, saturation: domain, mode: global, imageDimming: global, activation: host, useMyTheme: domain });
    assert.equal(value.activation, "on");
    assert.equal(value.useMyTheme, true);
    assert.deepEqual(value, atPage(snapshot(...records.reverse())));
});

test("matching scope discovery returns the domain and every canonical nested section prefix", () => {
    assert.deepEqual(evaluate({op: "matching-scopes", url}), [
        domain, host,
        {...docs, path: "/"}, docs, {...docs, path: "/docs/"},
        guides, {...guides, path: "/docs/guides/"},
        {...page, kind: "section"}, page,
    ]);
});

test("render candidates fall back from invalid effective values to the selected theme before broader owners", () => {
    const custom = theme("custom");
    const value = evaluate({op: "render", url, saved: snapshot(
        record(host, {
            theme: "custom", background: "blue", text: "navy", link: "green",
            brightness: 80, contrast: 90, saturation: 95, warmth: 20, imageDimming: 15,
        }),
        record(page, {
            background: "currentColor", text: "var(--missing-text)", link: "inherit",
            brightness: 250, contrast: -1, saturation: 201, warmth: 101, imageDimming: -1,
        }),
        record(custom, {
            background: "papayawhip", text: "ivory", link: "tomato",
            brightness: 112, contrast: 125, saturation: 120, warmth: 35, imageDimming: 60,
        }),
    )});

    const expectedColorValues = {
        background: ["currentColor", "papayawhip", "#202124"],
        text: ["var(--missing-text)", "ivory", "#e8eaed"],
        link: ["inherit", "tomato", "#90bfff"],
    };
    const expectedNumericValues = {
        brightness: [250, 112, 100],
        contrast: [-1, 125, 100],
        saturation: [201, 120, 100],
        warmth: [101, 35, 0],
        imageDimming: [-1, 60, 0],
    };
    const expectedSources = [page, custom, theme("graphite")];

    for (const [field, expectedValues] of Object.entries(expectedColorValues)) {
        const candidates = value.colorCandidates[field];
        assert.deepEqual(candidates.map(({value: candidate}) => candidate), expectedValues, field);
        assert.deepEqual(candidates.map(({source}) => source), expectedSources, field);
    }
    for (const [field, expectedValues] of Object.entries(expectedNumericValues)) {
        const candidates = value.numericCandidates[field];
        assert.deepEqual(candidates.map(({value: candidate}) => candidate), expectedValues, field);
        assert.deepEqual(candidates.map(({source}) => source), expectedSources, field);
    }
});

test("preview retargets the same edits, uses the latest snapshot, and discards without saving", () => {
    const earlier = snapshot(record(host, { link: "blue" }), record(page, { link: "green" }));
    const changed = { revision: 4, records: [...earlier.records, record(domain, { warmth: 30 })] };
    const before = JSON.stringify(changed);
    const edits = { link: "yellow", brightness: 92 };
    const initial = atPage(earlier, { scope: host, edits });
    assert.equal(initial.appearance.link, "green");
    assert.deepEqual(initial.sources.link, page);
    const refreshed = atPage(changed, { scope: host, edits });
    assert.equal(refreshed.revision, 4);
    assert.equal(refreshed.appearance.warmth, 30);
    assert.equal(refreshed.appearance.brightness, 92);
    assert.deepEqual(refreshed.sources.brightness, host);
    const retargeted = atPage(changed, { scope: page, edits });
    assert.equal(retargeted.appearance.link, "yellow");
    assert.deepEqual(retargeted.sources.link, page);
    const removed = atPage(changed, { scope: page, edits: { link: null } });
    assert.equal(removed.appearance.link, "blue");
    assert.deepEqual(removed.sources.link, host);
    const discarded = atPage(changed);
    assert.equal(discarded.appearance.link, "green");
    assert.equal(discarded.appearance.warmth, 30);
    assert.equal(discarded.appearance.brightness, 100);
    assert.equal(JSON.stringify(changed), before);
});

test("the popup's admitted save target determines the patch and the actual page appearance", async () => {
    const { openPopup } = await import("../src/popup.ts");
    const context = { tab: 1, frame: 0, document: "d", connection: "c", profile: "normal", privateBrowsing: false, navigation: 1, topURL: url };
    const route = { extensionID: "sample", url: "safari-web-extension://sample/popup.html" };
    const saved = snapshot(record(host, { link: "blue", brightness: 96, text: "white" }));
    for (const [destination, target] of [["global", global], ["selected", host]]) {
        const editor = openPopup({ id: "sample", url: route.url }, route, context, { scope: host, expected: "site-instance" }, 3, () => context);
        editor.edit("link", "yellow");
        editor.edit("brightness", null);
        assert.equal(atPage(saved, { scope: host, edits: editor.draft }).appearance.link, "yellow");
        let patch;
        const reply = await editor.save(destination, async () => context, async command => {
            patch = evaluate({ op: "patch", target: command.target, edits: command.edits });
            return { version: 1, operationID: command.operationID, revision: 4,
                scope: command.target.scope, incarnation: command.target.expected };
        });
        assert.equal(reply.status, "saved");
        assert.deepEqual(patch, { scope: target, edits: { link: "yellow", brightness: null } });
        assert.deepEqual(editor.draft, {});
        // These rows represent the authoritative store's reply after its explicit removals.
        const records = destination === "global" ? [...saved.records, record(global, { link: "yellow" })]
            : [record(host, { link: "yellow", text: "white" })];
        const actual = atPage({ revision: 4, records });
        assert.equal(actual.appearance.link, destination === "global" ? "blue" : "yellow");
        assert.equal(actual.appearance.brightness, destination === "global" ? 96 : 100);
        assert.equal(actual.appearance.text, "white");
    }
});

test("the popup stops projecting its draft into the resolver on a same-page fragment change", async () => {
    const { openPopup } = await import("../src/popup.ts");
    const context = { tab: 1, frame: 0, document: "d", connection: "c", profile: "normal", privateBrowsing: false, navigation: 1, topURL: url };
    let observed = context;
    const route = { extensionID: "sample", url: "safari-web-extension://sample/popup.html" };
    const editor = openPopup({ id: "sample", url: route.url }, route, context, { scope: host, expected: null }, 3, () => observed);
    const saved = snapshot(record(host, { link: "blue" }));
    const previewLink = () => {
        const edits = editor.draft;
        const draft = Object.keys(edits).length ? { scope: host, edits } : undefined;
        return evaluate({ op: "resolve", url: observed.topURL, saved, draft }).appearance.link;
    };
    editor.edit("link", "yellow");
    assert.equal(previewLink(), "yellow");
    observed = { ...context, topURL: `${url}#next` };
    assert.equal(previewLink(), "blue");
    observed = context;
    assert.equal(previewLink(), "blue");
});

test("deletion redirects stale references, while missing and cyclic replacements restore inheritance", () => {
    const records = [record(global, { theme: "ocean" }), record(host, { theme: "archived", link: "green" }),
        record(theme("archived"), { text: "stale" }), record(theme("dusk"), { text: "linen" })];
    const resolved = replacements => atPage({ ...snapshot(...records), replacements });
    const replacement = resolved({ archived: "retired", retired: "dusk" });
    assert.equal(replacement.appearance.theme, "dusk");
    assert.deepEqual(replacement.sources.theme, host);
    assert.equal(replacement.appearance.text, "linen");
    assert.deepEqual(replacement.sources.text, theme("dusk"));
    assert.equal(replacement.appearance.link, "green");
    for (const replacements of [{ archived: null }, { archived: "missing" }, { archived: "loop", loop: "archived" }]) {
        const inherited = resolved(replacements);
        assert.equal(inherited.appearance.theme, "ocean");
        assert.deepEqual(inherited.sources.theme, global);
        assert.equal(inherited.appearance.link, "green");
    }
    const live = atPage(snapshot(record(host, { theme: "dusk" }), record(theme("dusk"), { text: "ivory" })));
    assert.equal(live.appearance.text, "ivory");
});

test("guided removal reveals each broader owner, even when the override equals the built-in value", () => {
    const broad = record(global, { link: "#90bfff" });
    const site = record(host, { link: "blue" });
    const narrow = record(page, { link: "green", brightness: 90 });
    const all = recovery(snapshot(broad, site, narrow));
    const links = all.overrides.find(entry => entry.field === "link");
    assert.deepEqual(links.owners.map(owner => [owner.scope, owner.affects]),
        [[page, "this-page"], [host, "this-host"], [global, "all-websites"]]);
    const selected = evaluate({ op: "patch", target: { scope: links.owners[0].scope }, edits: { link: null } });
    assert.deepEqual(selected, { scope: page, edits: { link: null } });
    const afterPage = recovery(snapshot(broad, site, record(page, { brightness: 90 })));
    assert.deepEqual(afterPage.overrides.find(o => o.field === "link").owners[0].scope, host);
    assert.deepEqual(afterPage.overrides.find(o => o.field === "brightness").owners[0].scope, page);
    const afterHost = recovery(snapshot(broad));
    assert.equal(afterHost.unmodifiedBuiltIn, false);
    assert.deepEqual(afterHost.overrides[0].owners[0].scope, global);
    assert.equal(recovery(snapshot()).unmodifiedBuiltIn, true);
    assert.equal(recovery(snapshot(record(global, { theme: "custom" }), record(theme("custom"), {}))).unmodifiedBuiltIn, false);
});

test("saved built-in edits and deletions cannot alter a built-in theme", () => {
    const bad = { ...snapshot(record(theme("graphite"), { link: "forged" })), replacements: { graphite: "invented" } };
    const result = atPage(bad);
    assert.equal(result.appearance.link, "#90bfff");
    assert.deepEqual(result.quarantined, [{ index: 0, reason: "immutable-built-in" }]);
    assert.deepEqual(result.sources.link, theme("graphite"));
});

test("quarantined scopes and duplicate migrated keys cannot contribute via input order", () => {
    const bad = record({ ...docs, path: "/docs/.." }, { link: "should-never-apply" });
    const old = record({ ...domain, psl: "tldts-6.1.86" }, { link: "old" });
    const current = record(domain, { link: "new" });
    for (const collision of [[current, old], [old, current]]) {
        const result = evaluate({ op: "resolve", source: "committed", url, saved: snapshot(bad, ...collision) });
        assert.equal(result.appearance.link, "#90bfff");
        assert.deepEqual(result.quarantined, [{ index: 0, reason: "invalid-path" },
            { index: 1, reason: "duplicate-scope" }, { index: 2, reason: "duplicate-scope" }]);
    }
    assert.equal(evaluate({ op: "resolve", source: "committed", url, saved: snapshot(old) }).appearance.link, "old");
});

test("committed malformed fields fail closed while imported rows remain quarantined", () => {
    const saved = snapshot(
        record(host, { activation: "off", background: "\uFEFF" }),
    );
    assert.deepEqual(evaluate({ op: "resolve", source: "committed", url, saved }), { error: "invalid-snapshot" });

    const imported = evaluate({ op: "resolve", source: "imported", url, saved });
    assert.equal(imported.activation, "off");
    assert.deepEqual(imported.quarantined, [{ index: 0, reason: "invalid-fields" }]);

    const invalidIdentity = record({ ...docs, path: "/docs/.." }, { link: "never-applies" });
    const migrated = evaluate({ op: "resolve", source: "committed", url, saved: snapshot(invalidIdentity) });
    assert.equal(migrated.appearance.link, "#90bfff");
    assert.deepEqual(migrated.quarantined, [{ index: 0, reason: "invalid-path" }]);
});

test("committed malformed scope structure fails closed while unsafe identities stay quarantined", () => {
    for (const scope of [
        { kind: "future", host: "books.example" },
        { kind: "host", host: "books.example", extra: true },
        { kind: "host" },
        { kind: "host", host: 42 },
    ]) {
        const saved = snapshot(record(scope, { activation: "on" }));
        assert.deepEqual(evaluate({ op: "resolve", source: "committed", url, saved }), { error: "invalid-snapshot" });
        assert.deepEqual(evaluate({ op: "resolve", source: "imported", url, saved }).quarantined,
            [{ index: 0, reason: "invalid-scope" }]);
    }

    const unsafePath = snapshot(record({ ...docs, path: "/docs/.." }, { link: "never-applies" }));
    const migrated = evaluate({ op: "resolve", source: "committed", url, saved: unsafePath });
    assert.equal(migrated.appearance.link, "#90bfff");
    assert.deepEqual(migrated.quarantined, [{ index: 0, reason: "invalid-path" }]);
});

test("an imported Off row stays inactive when duplicate migrated scopes are quarantined", () => {
    const malformedOff = record(host, { activation: "off", background: "\uFEFF" });
    const duplicate = record(host, { link: "ignored" });
    for (const records of [[malformedOff, duplicate], [duplicate, malformedOff]]) {
        const result = evaluate({ op: "resolve", source: "imported", url, saved: snapshot(...records) });
        assert.equal(result.activation, "off");
        assert.equal(result.appearance.link, "#90bfff");
        assert.ok(result.quarantined.some((entry) => entry.reason === "duplicate-scope"));
        assert.ok(result.quarantined.some((entry) => entry.reason === "invalid-fields"));
    }
});

test("malformed snapshots, policy drafts and unavailable edit targets fail explicitly", () => {
    assert.deepEqual(atPage({ revision: -1, records: [] }), { error: "invalid-snapshot" });
    assert.deepEqual(atPage(snapshot(), { scope: host, edits: { useMyTheme: true } }), { error: "invalid-fields" });
    assert.deepEqual(atPage(snapshot(), { scope: { ...host, host: "elsewhere.example.com" }, edits: { link: "blue" } }),
        { error: "unrelated-scope" });
    assert.deepEqual(evaluate({ op: "patch", target: { scope: device }, edits: { activation: "schedule" } }),
        { scope: device, edits: { activation: "schedule" } });
});

test("dotted and undotted migrated keys coexist and keep separate source scopes", () => {
    const previous = "tldts-6.1.86";
    const rooted = { ...domain, host: "example.com." };
    const saved = snapshot(record({ ...domain, psl: previous }, { link: "blue" }),
        record({ ...rooted, psl: previous }, { link: "green" }));
    for (const [address, color, source] of [
        ["https://www.example.com/docs", "blue", domain],
        ["https://www.example.com./docs", "green", rooted],
    ]) {
        const result = evaluate({ op: "resolve", source: "committed", url: address, saved });
        assert.deepEqual(result.quarantined, []);
        assert.equal(result.appearance.link, color);
        assert.deepEqual(result.sources.link, source);
    }
});

test("committed invalid theme IDs fail closed while imported identities stay quarantined", () => {
    for (const malformed of ["dusk\u0000extra", " \t\u00a0"]) {
        const saved = snapshot(record({ kind: "theme", themeID: malformed }, { activation: "on" }));
        assert.deepEqual(evaluate({ op: "resolve", source: "committed", url, saved }), { error: "invalid-snapshot" });
        const imported = evaluate({ op: "resolve", source: "imported", url, saved });
        assert.deepEqual(imported.quarantined, [{ index: 0, reason: "invalid-scope" }]);
    }
});

test("unrepresentable theme identifiers cannot enter a patch or a deletion chain", () => {
    const malformed = "dusk\u0000extra";
    assert.deepEqual(evaluate({ op: "patch", target: { scope: host }, edits: { theme: malformed } }), { error: "invalid-fields" });
    assert.deepEqual(atPage({ ...snapshot(), replacements: { dusk: malformed } }), { error: "invalid-snapshot" });
    assert.deepEqual(atPage({ ...snapshot(), replacements: { [malformed]: null } }), { error: "invalid-snapshot" });
});

test("render projection keeps raw color values and supplies ordered theme fallbacks", () => {
    const custom = theme("night");
    const saved = snapshot(
        record(global, { theme: "night" }),
        record(custom, { background: "rgb(8 12 16 / nope)", text: "ivory", link: "blue" }),
        record(host, { background: "var(--missing-background)" }),
    );
    const before = JSON.stringify(saved);
    const result = evaluate({ op: "render", source: "committed", url, saved });

    assert.equal(result.appearance.background, "var(--missing-background)");
    assert.deepEqual(result.colorCandidates.background, [
        { value: "var(--missing-background)", source: host },
        { value: "rgb(8 12 16 / nope)", source: custom },
        { value: "#202124", source: theme("graphite") },
    ]);
    assert.equal(result.appearance.text, "ivory");
    assert.deepEqual(result.colorCandidates.text, [
        { value: "ivory", source: custom },
        { value: "#e8eaed", source: theme("graphite") },
    ]);
    assert.equal(JSON.stringify(saved), before);
});

test("render projection keeps finite adjustments and supplies bounded fallback candidates", () => {
    const custom = theme("night");
    const saved = snapshot(
        record(global, {theme: "night"}),
        record(custom, {brightness: 140, contrast: 201, saturation: 150, warmth: 40, imageDimming: 60}),
        record(host, {brightness: 250, contrast: -1, saturation: 250, warmth: 101, imageDimming: -1}),
    );
    const before = JSON.stringify(saved);
    const result = evaluate({op: "render", source: "committed", url, saved});

    assert.deepEqual({
        brightness: result.appearance.brightness,
        contrast: result.appearance.contrast,
        saturation: result.appearance.saturation,
        warmth: result.appearance.warmth,
        imageDimming: result.appearance.imageDimming,
    }, {brightness: 250, contrast: -1, saturation: 250, warmth: 101, imageDimming: -1});
    assert.deepEqual(result.numericCandidates.brightness, [
        {value: 250, source: host},
        {value: 140, source: custom},
        {value: 100, source: theme("graphite")},
    ]);
    assert.deepEqual(result.numericCandidates.contrast, [
        {value: -1, source: host},
        {value: 201, source: custom},
        {value: 100, source: theme("graphite")},
    ]);
    assert.deepEqual(result.numericCandidates.saturation, [
        {value: 250, source: host},
        {value: 150, source: custom},
        {value: 100, source: theme("graphite")},
    ]);
    assert.deepEqual(result.numericCandidates.warmth, [
        {value: 101, source: host},
        {value: 40, source: custom},
        {value: 0, source: theme("graphite")},
    ]);
    assert.deepEqual(result.numericCandidates.imageDimming, [
        {value: -1, source: host},
        {value: 60, source: custom},
        {value: 0, source: theme("graphite")},
    ]);
    assert.equal(JSON.stringify(saved), before);
});

test("render preview edits active custom themes without writing them", () => {
    const custom = theme("night");
    const other = theme("other");
    const saved = snapshot(
        record(global, { theme: "night" }),
        record(custom, { background: "#182838" }),
        record(other, { background: "#314253" }),
    );
    const draft = { scope: custom, edits: { background: "#263746", brightness: 72 } };
    const result = evaluate({ op: "render", source: "committed", url, saved, draft });

    assert.equal(result.appearance.background, "#263746");
    assert.equal(result.appearance.brightness, 72);
    assert.deepEqual(result.sources.background, custom);
    assert.deepEqual(result.colorCandidates.background[0], { value: "#263746", source: custom });
    assert.deepEqual(saved.records[1].fields, { background: "#182838" });

    const otherPreview = evaluate({ op: "render", source: "committed", url, saved,
        draft: { scope: other, edits: { background: "#263746" } } });
    assert.equal(otherPreview.appearance.theme, "other");
    assert.equal(otherPreview.appearance.background, "#263746");
    assert.deepEqual(otherPreview.sources.background, other);
    assert.deepEqual(saved.records[2].fields, { background: "#314253" });

    assert.deepEqual(evaluate({ op: "render", source: "committed", url, saved,
        draft: { scope: theme("missing"), edits: { background: "#263746" } } }), { error: "unrelated-scope" });
});
