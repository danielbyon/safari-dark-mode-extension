import assert from "node:assert/strict";
import {readFile, rm} from "node:fs/promises";
import test, {after} from "node:test";
import vm from "node:vm";
import {JSDOM} from "jsdom";
import {buildPublicComparison} from "../scripts/build-public-comparison.mjs";

const wiki = "https://en.wikipedia.org/w/index.php?title=Color_vision&oldid=1388237252";
const mdn = "https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/input";
const map = "https://www.openstreetmap.org/#map=15/51.5074/-0.1278";
const output = await buildPublicComparison();
after(() => rm(new URL("../", output), {recursive: true}));
const entry = await readFile(new URL("scripts/comparison-content.js", output), "utf8");

function start(href, {navigation = true, granted = true, framed = false} = {}) {
    const location = {href};
    const events = new globalThis.EventTarget();
    const history = new globalThis.EventTarget();
    let handle;
    const scope = {URL, location, navigation: navigation ? history : undefined, top: framed ? {} : null,
        addEventListener: events.addEventListener.bind(events),
        browser: {runtime: {onMessage: {addListener(callback) { handle = callback; }}}}};
    const {before, after} = splitEntry(entry);
    const topLevel = framed ? "" : "globalThis.top = globalThis;\n";
    if (granted) vm.runInNewContext(topLevel + before + `globalThis.DarkReader = {
        enable() { this.enabled = true; }, disable() { this.enabled = false; },
        isEnabled() { return Boolean(this.enabled); }
    };` + after, scope);
    function send(action, enabled) {
        let response;
        handle?.({channel: "website-renderer-probe", action, enabled}, {}, (reply) => { response = reply; });
        return response;
    }
    function navigate(url, sameDocument = true) {
        const event = new globalThis.Event("navigate");
        Object.assign(event, {destination: {url, sameDocument}});
        history.dispatchEvent(event);
        location.href = url;
        history.dispatchEvent(new globalThis.Event("currententrychange"));
    }
    return {scope, location, send, navigate, events};
}

function splitEntry(source) {
    const [before, rendererAndEnd] = source.split("/* Frozen renderer begins */\n");
    const [renderer, after] = rendererAndEnd.split("\n/* Frozen renderer ends */");
    return {before, renderer, after};
}

test("packages only exact hosts and document paths, with the frozen renderer embedded byte for byte", async () => {
    const manifest = JSON.parse(await readFile(new URL("manifest.json", output), "utf8"));
    assert.deepEqual(manifest.host_permissions, ["https://en.wikipedia.org/*", "https://developer.mozilla.org/*", "https://www.openstreetmap.org/*"]);
    assert.deepEqual(manifest.content_scripts[0].matches, [new URL(wiki).origin + "/w/index.php", mdn, "https://www.openstreetmap.org/"]);
    assert.equal(manifest.content_scripts[0].all_frames, false);
    for (const key of ["background", "web_accessible_resources", "permissions", "optional_permissions"]) assert.equal(manifest[key], undefined);
    const renderer = await readFile(new URL("vendor/darkreader.js", output), "utf8");
    assert.equal(splitEntry(entry).renderer, renderer);
    assert.notEqual(manifest.name, "Website Renderer Feasibility Probe");
});

test("approved pages are manual and unsupported documents never initialize the renderer", () => {
    for (const url of [wiki, wiki + "#Wavelength", mdn, mdn + "#input_types", map]) {
        const page = start(url);
        assert.equal(page.scope.DarkReader, undefined);
        assert.equal(page.send("get-state").enabled, false);
        assert.equal(page.send("set-enabled", true).enabled, true);
        assert.equal(page.send("set-enabled", false).enabled, false);
    }
    for (const url of [wiki.replace("7252", "7253"), wiki + "&oldid=1", wiki.replace("Color_vision", "Cat"),
        mdn + "/other", mdn + "?other=1", map.replace("www.", ""), map.replace(".org", ".org:444"),
        map.replace("51.5074", "48.8566"), map + "&layers=T", "http://localhost:4174/fixture.html"]) {
        const page = start(url);
        assert.equal(page.send("set-enabled", true), undefined, url);
        assert.equal(page.scope.DarkReader, undefined, url);
    }
    for (const options of [{navigation: false}, {granted: false}, {framed: true}]) {
        const page = start(mdn, options);
        assert.equal(page.send("set-enabled", true), undefined);
        assert.equal(page.scope.DarkReader, undefined);
    }
});

test("navigation preserves approved same-document actions and retires a departed document", () => {
    const page = start(map);
    assert.equal(page.send("set-enabled", true).enabled, true);
    page.navigate(map.replace("15/", "16/"));
    assert.equal(page.send("get-state").enabled, true);
    page.navigate(map.replace("51.5074", "48.8566"));
    assert.equal(page.scope.DarkReader.isEnabled(), false);
    page.navigate(map);
    assert.equal(page.send("set-enabled", true).ok, false);
    const changed = start(wiki);
    changed.location.href = wiki + "&oldid=1";
    assert.equal(changed.send("set-enabled", true).ok, false);
    assert.equal(changed.scope.DarkReader, undefined);
    const hidden = start(mdn);
    hidden.send("set-enabled", true);
    hidden.events.dispatchEvent(new globalThis.Event("pagehide"));
    assert.equal(hidden.scope.DarkReader.isEnabled(), false);
    assert.equal(hidden.send("set-enabled", true).ok, false);
});

test("failed activation attempts teardown and retires documents with failed cleanup", () => {
    const page = start(mdn);
    page.send("set-enabled", true);
    const renderer = page.scope.DarkReader;
    renderer.enable = () => {
        renderer.enabled = "partial";
        throw new Error("setup failed");
    };
    assert.equal(page.send("set-enabled", true).error, "renderer-operation-failed");
    assert.equal(renderer.enabled, false);
    renderer.disable = () => { throw new Error("cleanup failed"); };
    assert.equal(page.send("set-enabled", true).error, "renderer-operation-failed");
    assert.equal(page.send("get-state").ok, false);
});

test("packaged renderer disable restores latest authored metadata and inline state", async (t) => {
    const {window} = new JSDOM('<!doctype html><meta name="theme-color" content="#f0f0f0"><p style="color:#223344">Sample</p>',
        {url: mdn, runScripts: "outside-only", pretendToBeVisual: true});
    t.after(() => window.close());
    window.navigation = new window.EventTarget();
    window.SVGStyleElement ??= class extends window.SVGElement {};
    window.SVGTextElement ??= class extends window.SVGElement {};
    let handle;
    window.browser = {runtime: {onMessage: {addListener(callback) { handle = callback; }}}};
    window.eval(entry);
    const send = (enabled) => {
        let response;
        handle({channel: "website-renderer-probe", action: "set-enabled", enabled}, {}, (reply) => { response = reply; });
        return response;
    };
    assert.equal(send(true).enabled, true);
    const meta = window.document.querySelector("meta");
    const paragraph = window.document.querySelector("p");
    meta.content = "#f1debf";
    paragraph.style.color = "#334455";
    await new Promise((resolve) => setImmediate(resolve));
    assert.equal(send(false).enabled, false);
    assert.equal(meta.content, "#f1debf");
    assert.equal(paragraph.style.color, "rgb(51, 68, 85)");
    assert.equal(window.document.documentElement.dataset.darkreaderMode, undefined);
});
