import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import test from "node:test";
import {JSDOM} from "jsdom";
import {readAdaptedRenderer} from "../scripts/adapted-renderer.mjs";

const read = (file) => readFile(new URL(file, import.meta.url), "utf8");
const renderer = process.env.RENDERER_UNDER_TEST
    ? await readFile(process.env.RENDERER_UNDER_TEST, "utf8")
    : (await readAdaptedRenderer()).toString("utf8");
const bridge = await read("../scripts/message-bridge.js");
const preview = await read("../scripts/preview-eligibility-fixture.js");
const nativeControls = await read("../fixtures/native-dark-controls.js");
const previewInputs = "permission=granted&access=valid&pauseEverywhere=off&savedPreference=on&nativeDark=on";

function fixture(t, pathname = "/fixture.html?nativeFixture=off") {
    const {window} = new JSDOM(`<!doctype html><html>
        <head><style>p { color: #242424; }</style></head>
        <body><section class="card"><p class="compatibility-fixture-mark">Native theme sample</p><p id="preview-result"></p></section></body>
        </html>`, {url: "http://localhost" + pathname, pretendToBeVisual: true, runScripts: "dangerously"});
    t.after(() => window.close());
    window.SVGStyleElement ??= class extends window.SVGElement {};
    window.SVGTextElement ??= class extends window.SVGElement {};
    const {document} = window;
    const root = document.documentElement;
    window.eval(nativeControls);
    const hasNative = () => root.classList.contains("wp-dark-mode-active") &&
        root.dataset.wpDarkModeActive === "fixture";
    const toggleNative = () => document.querySelector(".card button").click();
    const status = () => document.getElementById("native-dark-state").textContent;
    let handler;
    window.browser = {runtime: {onMessage: {addListener(listener) { handler = listener; }}}};
    window.eval(bridge);
    window.eval(renderer);
    const send = (enabled) => {
        let result;
        handler({channel: "website-renderer-probe", action: "set-enabled", enabled}, {}, (response) => { result = response; });
        return result;
    };
    const settle = () => new Promise((resolve) => window.requestAnimationFrame(resolve));
    return {
        window, root, status, toggleNative, hasNative, send, settle,
        runPreview: () => window.eval(preview),
        mode: () => root.getAttribute("data-darkreader-mode"),
    };
}

test("ordinary activation leaves existing website-native dark markers and plugin alone", async (t) => {
    const page = fixture(t, "/fixture.html?nativeFixture=on");
    assert.equal(page.hasNative(), true);
    assert.equal(page.send(true).enabled, true);
    assert.equal(page.mode(), "dynamic");
    await page.settle();
    assert.equal(page.hasNative(), true);
    assert.equal(page.root.dataset.wpDarkModePreset, "fixture");
    assert.match(page.status(), /Plugin deactivations: 0\. Conflict events: 0\./);
});

test("the site can change its native dark state during rendering and after disable", async (t) => {
    const page = fixture(t);
    assert.equal(page.send(true).enabled, true);
    page.toggleNative();
    await page.settle();
    const enabledTransition = page.hasNative();
    page.toggleNative();
    await page.settle();
    assert.equal(page.hasNative(), false);

    assert.equal(page.send(false).enabled, false);
    assert.equal(page.mode(), null);
    page.toggleNative();
    await page.settle();
    assert.deepEqual([enabledTransition, page.hasNative()], [true, true]);
    assert.match(page.status(), /Plugin deactivations: 0\. Conflict events: 0\./);
});

test("an explicit preview can overlap the site's native appearance without deactivating it", async (t) => {
    const page = fixture(t, "/preview-fixture.html?" + previewInputs + "&syntheticPreview=1&nativeFixture=on");
    assert.equal(page.send(true).error, "fixture-appearance-preserved");
    assert.equal(page.mode(), null);
    assert.equal(page.hasNative(), true);

    page.runPreview();
    await page.settle();
    assert.equal(page.mode(), "dynamic");
    assert.match(page.window.document.getElementById("preview-result").textContent, /enabled with its bundled compatibility fix/);
    assert.equal(page.hasNative(), true);
    assert.match(page.status(), /Plugin deactivations: 0\. Conflict events: 0\./);
    assert.equal(page.send(false).enabled, false);
    assert.equal(page.mode(), null);
    assert.equal(page.hasNative(), true);
});
