import assert from "node:assert/strict";
import { mkdir, mkdtemp, readFile, readdir, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { runInNewContext } from "node:vm";
import { stageMarkerPackage, verifyMarkerPackage } from "../scripts/marker-only.mjs";

const buildRoot = fileURLToPath(new URL("../.build/", import.meta.url));
const lab = {top: "http://127.0.0.1:56712", frame: "http://localhost:56712",
    resource: "http://127.0.0.1:56713", denied: "http://localhost:56713"};

test("marker staging pins the lab origins and produces only its own MV3 resources", async t => {
    await mkdir(buildRoot, {recursive: true});
    const out = await mkdtemp(join(buildRoot, "marker-package-test-"));
    t.after(() => rm(out, {recursive: true, force: true}));
    for (const override of [{top: "http://127.0.0.1:8787"}, {frame: "http://[::1]:56712"},
        {resource: "https://example.test"}, {denied: "http://localhost:56714"}]) {
        await assert.rejects(stageMarkerPackage(out, {...lab, ...override}), /exact marker lab origins/);
    }
    await stageMarkerPackage(out, lab);
    const staged = join(out, "mv3-marker-only");
    const dir = join(staged, "extension");
    const files = ["background.js", "manifest.json", "marker-only.js", "marker-popup.js", "popup.html"];
    assert.deepEqual(await readdir(out), ["mv3-marker-only"]);
    assert.deepEqual((await readdir(dir)).sort(), files);
    const manifestPath = join(dir, "manifest.json");
    const original = await readFile(manifestPath);
    const manifest = JSON.parse(original);
    const hosts = ["http://127.0.0.1/*", "http://localhost/*"];
    assert.equal(manifest.manifest_version, 3);
    assert.deepEqual(manifest.permissions, ["storage", "tabs", "webNavigation", "alarms"]);
    assert.deepEqual(manifest.host_permissions, hosts);
    assert.deepEqual(manifest.content_scripts, [{matches: hosts, all_frames: true, run_at: "document_start", js: ["marker-only.js"]}]);
    assert.deepEqual(manifest.background, {service_worker: "background.js"});
    assert.equal(manifest.action.default_popup, "popup.html");
    assert.equal(manifest.web_accessible_resources, undefined);
    for (const name of ["marker-only.js", "marker-popup.js", "popup.html"]) {
        assert.doesNotMatch(await readFile(join(dir, name), "utf8"), /candidate|darkreader|packaged-control|\bimport\s*\(/i);
    }
    const background = await readFile(join(dir, "background.js"), "utf8");
    for (const name of ["background.js", "marker-only.js"]) {
        const script = await readFile(join(dir, name), "utf8");
        const compiled = new Set(script.match(/https?:\/\/[a-z0-9.]+:\d+/gi));
        assert.deepEqual(compiled, new Set(Object.values(lab)));
    }
    assert.doesNotMatch(background, /createCandidateLoader|privileged-get-dispatched|packaged-control|darkreader/i);

    const receiptPath = join(staged, "resources.sha256.json");
    const firstReceipt = await readFile(receiptPath, "utf8");
    await stageMarkerPackage(out, JSON.stringify(lab));
    assert.equal(await readFile(receiptPath, "utf8"), firstReceipt);

    await writeFile(join(dir, "unlisted.bin"), "extra");
    await assert.rejects(verifyMarkerPackage(staged, dir), /Unexpected marker package files/);
    await rm(join(dir, "unlisted.bin"));
    await writeFile(manifestPath, JSON.stringify({...manifest, web_accessible_resources: []}));
    await assert.rejects(verifyMarkerPackage(staged, dir));
    await writeFile(manifestPath, original);
    await writeFile(join(dir, "popup.html"), '<option value="candidate">Candidate</option>');
    await assert.rejects(verifyMarkerPackage(staged, dir), /candidate/);
});

test("the staged editor uses the trusted popup protocol and the background refuses document reads", async t => {
    await mkdir(buildRoot, {recursive: true});
    const out = await mkdtemp(join(buildRoot, "marker-protocol-test-"));
    t.after(() => rm(out, {recursive: true, force: true}));
    await stageMarkerPackage(out, lab);
    const dir = join(out, "mv3-marker-only/extension");
    const actions = [], elements = new Map();
    const event = () => ({addListener(callback) { this.fire = callback; }});
    const port = {postMessage: message => actions.push(JSON.parse(JSON.stringify(message))), onMessage: event(), onDisconnect: event()};
    const popup = await readFile(join(dir, "popup.html"), "utf8");
    for (const [, id] of popup.matchAll(/ id="([^"]+)"/g)) elements.set(id, {});
    const runtime = {connect({name}) { assert.equal(name, "probe-editor"); return port; }};
    runInNewContext(await readFile(join(dir, "marker-popup.js"), "utf8"), {
        browser: {runtime}, document: {getElementById: id => elements.get(id)},
    });
    elements.get("role").value = "top";
    for (const id of ["deny", "allow", "ask", "tab-on", "tab-restore"]) elements.get(id).onclick();
    elements.get("pause").checked = true;
    elements.get("pause").onchange();
    assert.deepEqual(actions, [
        {type: "action", action: "refresh"},
        ...["deny", "allow", "ask"].map(expected => ({type: "action", action: "calibrate", value: {role: "top", expected}})),
        {type: "action", action: "override", value: "on"}, {type: "action", action: "override", value: "restore"},
        {type: "action", action: "pause", value: true},
    ]);

    const api = {runtime: {id: "marker", onConnect: event(), onMessage: event()}, storage: {local: {get: async () => ({})}},
        tabs: {onCreated: event(), onRemoved: event(), onActivated: event()}};
    runInNewContext(await readFile(join(dir, "background.js"), "utf8"), {browser: api, crypto, URL, fetch: assert.fail});
    const replies = [];
    const connection = "b".repeat(32);
    const doc = {name: `probe-document:${connection}`, sender: {id: "marker", frameId: 0, tab: {id: 7, incognito: false},
        url: `${lab.top}/page.html`, origin: lab.top}, onMessage: event(), onDisconnect: event(),
        postMessage: message => replies.push(message), disconnect: assert.fail};
    api.runtime.onConnect.fire(doc);
    const challenge = replies.find(reply => reply.type === "challenge")?.challenge;
    assert.ok(challenge);
    const registration = "a".repeat(32);
    const registered = await api.runtime.onMessage.fire({type: "register-document", registration, connection, challenge}, doc.sender);
    assert.equal(registered?.type, "registered");
    const binding = {registration, connection, instance: registered.instance};
    doc.onMessage.fire({type: "ready", ...binding});
    doc.onMessage.fire({type: "read", ...binding, id: 1, revision: 1, url: `${lab.resource}/css/opaque.css`});
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(replies.find(reply => reply.type === "read-result")?.reason, "marker-only");
});
