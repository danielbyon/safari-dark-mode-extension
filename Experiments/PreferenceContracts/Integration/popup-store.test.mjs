import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import test from "node:test";
import { fileURLToPath } from "node:url";
import { openPopup, UncertainDelivery } from "../Web/src/popup.ts";
import { evaluate } from "../Web/src/resolver.ts";

// The package's debug build supplies the writer before the integration tests run.
const writer = fileURLToPath(new URL("../.build/debug/PreferenceWriter", import.meta.url));
const route = { extensionID: "fixture", url: "safari-web-extension://fixture/popup.html" };
const sender = { id: route.extensionID, url: route.url };
const context = { profile: "fixture", privateBrowsing: false, tab: 1, frame: 0,
    document: "document", connection: "connection", navigation: 1, topURL: "https://books.example/read" };
const scope = { kind: "host", host: "books.example" };

function database(t) {
    const directory = mkdtempSync(join(tmpdir(), "popup-preferences-"));
    t.after(() => rmSync(directory, { recursive: true, force: true }));
    return join(directory, "preferences.sqlite");
}

function apply(path, operation) {
    const result = spawnSync(writer, [path], {
        input: JSON.stringify(operation) + "\n", encoding: "utf8",
        env: { ...process.env, LLVM_PROFILE_FILE: join(dirname(path), "writer-%p.profraw") },
    });
    if (result.error) throw result.error;
    assert.equal(result.signal, null);
    if (result.status !== 0) throw new Error(JSON.parse(result.stderr).code);
    return JSON.parse(result.stdout);
}

test("the store and resolver agree on blank strings without discarding a saved Off rule", t => {
    const path = database(t);
    const first = apply(path, { version: 1, operationID: crypto.randomUUID(), baseRevision: 0,
        target: { scope, expected: null }, action: "edit", edits: { activation: "off", link: "green" } });
    const target = { scope, expected: first.incarnation };
    const edit = edits => ({ version: 1, operationID: crypto.randomUUID(), baseRevision: first.revision,
        target, action: "edit", edits });
    for (const field of ["theme", "link", "text", "background"]) {
        for (const blank of ["\uFEFF", "\u2029\uFEFF "]) {
            const edits = { [field]: blank };
            assert.throws(() => apply(path, edit(edits)), /invalidOperation/);
            assert.deepEqual(evaluate({ op: "patch", target, edits }), { error: "invalid-fields" });
        }
    }
    // U+0085 is outside ECMAScript's trim set. Retain the exact value the resolver accepts.
    const saved = apply(path, edit({ link: "\u0085" }));
    assert.equal(saved.revision, 2);
    const resolved = evaluate({ op: "resolve", url: "https://books.example/",
        saved: { revision: saved.revision, records: [{ scope: saved.scope, fields: saved.fields }] } });
    assert.deepEqual(resolved.quarantined, []);
    assert.equal(resolved.activation, "off");
    assert.equal(resolved.appearance.link, "\u0085");
});

test("a legacy v2 Off rule with an unreadable field blocks the popup save before resolution", async t => {
    const path = database(t);
    const initial = apply(path, { version: 1, operationID: crypto.randomUUID(), baseRevision: 0,
        target: { scope, expected: null }, action: "edit", edits: { activation: "off", link: "green" } });
    const legacyFields = JSON.stringify({ activation: "off", link: "\uFEFF" });
    const db = new DatabaseSync(path);
    t.after(() => db.close());
    db.prepare("UPDATE preferences SET fields = ? WHERE incarnation = ?").run(legacyFields, initial.incarnation);
    const saved = { revision: initial.revision, records: [{ scope, fields: JSON.parse(legacyFields) }] };
    const imported = evaluate({ op: "resolve", source: "imported", url: context.topURL, saved });
    assert.equal(imported.activation, "off");
    assert.deepEqual(imported.quarantined, [{ index: 0, reason: "invalid-fields" }]);
    assert.deepEqual(evaluate({ op: "resolve", source: "committed", url: context.topURL, saved }),
        { error: "invalid-snapshot" });
    assert.deepEqual(evaluate({ op: "recovery", source: "imported", url: context.topURL, saved }),
        { theme: "graphite", unmodifiedBuiltIn: true, overrides: [] });

    const editor = openPopup(sender, route, context, { scope, expected: initial.incarnation }, initial.revision, () => context);
    editor.edit("text", "navy");
    await assert.rejects(editor.save("selected", async () => context, async command => apply(path, command)), /^Error: database$/);
    assert.deepEqual(editor.draft, { text: "navy" });
    assert.equal(db.prepare("SELECT fields FROM preferences WHERE incarnation = ?").get(initial.incarnation).fields, legacyFields);
    assert.equal(db.prepare("SELECT revision FROM store_revision WHERE id = 1").get().revision, initial.revision);
    assert.equal(db.prepare("SELECT count(*) AS count FROM receipts").get().count, 1);
});

test("a popup retries its actual Swift transaction after losing a committed reply", async t => {
    const path = database(t);
    const editor = openPopup(sender, route, context, { scope, expected: null }, 0, () => context);
    editor.edit("link", "blue");
    const commits = [];
    const result = await editor.save("selected", async () => context, async operation => {
        commits.push(apply(path, operation));
        if (commits.length === 1) throw new UncertainDelivery();
        return commits.at(-1);
    });
    assert.equal(result.status, "saved");
    assert.deepEqual(commits[1], commits[0]);
    assert.deepEqual(commits[0].scope, scope);
    assert.deepEqual(commits[0].fields, { link: "blue" });
    assert.equal(commits[0].revision, 1);
    assert.equal(editor.revision, 1);
    assert.deepEqual(editor.draft, {});
    editor.edit("link", "purple");
    const next = await editor.save("selected", async () => context, async operation => apply(path, operation));
    assert.equal(next.status, "saved");
    assert.equal(editor.revision, 2);
});

test("a popup edit admitted before a native delete cannot modify a recreated target", async t => {
    const path = database(t);
    const create = { version: 1, operationID: crypto.randomUUID(), baseRevision: 0,
        target: { scope, expected: null }, action: "edit", edits: { link: "blue" } };
    const initial = apply(path, create);
    const target = { scope, expected: initial.incarnation };
    const editor = openPopup(sender, route, context, target, initial.revision, () => context);
    editor.edit("link", "yellow");
    const result = editor.save("selected", async () => context, async admitted => {
        const removed = apply(path, { ...create, operationID: crypto.randomUUID(), baseRevision: initial.revision,
            target, action: "delete", edits: {} });
        const replacement = apply(path, { ...create, operationID: crypto.randomUUID(), baseRevision: removed.revision,
            edits: { link: "green" } });
        assert.notEqual(replacement.incarnation, initial.incarnation);
        return apply(path, admitted);
    });
    await assert.rejects(result, /targetChanged/);
    assert.deepEqual(editor.draft, { link: "yellow" });
    assert.equal(editor.revision, initial.revision);
});

test("only the explicit global action or an applicable website scope reaches the native writer", async t => {
    const path = database(t);
    const editorForHost = revision => openPopup(sender, route, context, { scope, expected: null }, revision, () => context);
    for (const target of [
        { scope: { kind: "global" }, expected: "global" },
        { scope: { kind: "device" }, expected: "device" },
        { scope: { kind: "theme", themeID: "dusk" }, expected: null },
        { scope: { ...scope, host: "elsewhere.example" }, expected: null },
        { scope: { kind: "page", host: scope.host, path: "/elsewhere" }, expected: null },
    ]) {
        const editor = editorForHost(0);
        editor.edit("link", "blue");
        editor.retarget(target);
        assert.equal((await editor.save("selected", async () => context, () => assert.fail("unexpected native write"))).status, "stale");
    }
    let current = context;
    const stale = openPopup(sender, route, context, { scope, expected: null }, 0, () => current);
    stale.edit("link", "yellow");
    const lookup = Promise.withResolvers();
    const attempted = stale.save("global", () => lookup.promise, async operation => apply(path, operation));
    current = { ...context, topURL: `${context.topURL}?other=1` };
    lookup.resolve(context);
    assert.equal((await attempted).status, "stale");
    assert.deepEqual(stale.draft, {});
    const section = { kind: "section", host: scope.host, path: "/read" };
    for (const [base, destination, expected] of [[0, "selected", section], [1, "global", { kind: "global" }]]) {
        const editor = editorForHost(base);
        editor.edit("link", "green");
        editor.retarget({ scope: section, expected: null });
        let persisted;
        const result = await editor.save(destination, async () => context, async command => {
            persisted = apply(path, command);
            return persisted;
        });
        assert.equal(result.status, "saved");
        assert.deepEqual(persisted.scope, expected);
        assert.deepEqual(persisted.fields, { link: "green" });
        assert.equal(persisted.revision, base + 1);
    }
});
