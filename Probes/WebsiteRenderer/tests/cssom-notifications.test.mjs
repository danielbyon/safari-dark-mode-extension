import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import test from "node:test";
import {JSDOM} from "jsdom";
import {readAdaptedRenderer} from "../scripts/adapted-renderer.mjs";

const source = (file) => readFile(new URL(file, import.meta.url), "utf8");
const manifest = JSON.parse(await source("../manifest.json"));
const bridge = await source("../scripts/message-bridge.js");
const renderer = process.env.RENDERER_UNDER_TEST
    ? await readFile(process.env.RENDERER_UNDER_TEST, "utf8")
    : (await readAdaptedRenderer()).toString("utf8");
const mainEntry = manifest.content_scripts.find((script) => script.world === "MAIN");
const pageScripts = await Promise.all((mainEntry?.js ?? []).map((file) => source("../" + file)));
const changeEvent = "website-renderer-cssom-change";

function fixture(t, beforeScripts = () => {}) {
    const {window} = new JSDOM(`<!doctype html><html><head>
        <style id="site-cssom">#target { background-color: #f4f4f4; color: #252525; }</style>
        <style id="unrelated">#other { background-color: #dddddd; }</style>
        </head><body><p id="target">Target</p><p id="other">Other</p></body></html>`, {
        pretendToBeVisual: true,
        runScripts: "outside-only",
        url: "http://localhost/fixture-csp.html",
    });
    const {document} = window;
    t.after(() => window.close());
    window.SVGStyleElement ??= class extends window.SVGElement {};
    window.SVGTextElement ??= class extends window.SVGElement {};
    let receiver;
    window.browser = {runtime: {onMessage: {addListener: (listener) => { receiver = listener; }}}};
    beforeScripts(window);
    pageScripts.forEach((script) => window.eval(script));
    window.eval(bridge);
    window.eval(renderer);
    const sheet = document.querySelector("#site-cssom").sheet;
    const send = (enabled) => {
        let response;
        receiver({channel: "website-renderer-probe", action: "set-enabled", enabled}, {}, (value) => { response = value; });
        assert.equal(response.ok, true);
        assert.equal(response.enabled, enabled);
    };
    const frame = () => new Promise((resolve) => window.requestAnimationFrame(resolve));
    const override = (selector) => [...document.querySelectorAll("style.darkreader--sync")]
        .flatMap((element) => [...(element.sheet?.cssRules ?? [])])
        .find((rule) => rule.selectorText === selector)?.style.backgroundColor;
    return {window, document, sheet, send, frame, override};
}

test("a same-count declaration change refreshes the generated color", async (t) => {
    const {sheet, send, frame, override} = fixture(t);
    send(true);
    assert.match(override("#target"), /f4f4f4/);
    sheet.cssRules[0].style.setProperty("background-color", "#f5a623");
    assert.equal(sheet.cssRules.length, 1);
    await frame();
    await frame();
    assert.match(override("#target"), /f5a623/);
});

test("rule insertion and deletion update the relevant renderer overrides", async (t) => {
    const {sheet, send, frame, override} = fixture(t);
    send(true);
    sheet.insertRule("#inserted { background-color: #d5eaff; }", 1);
    await frame();
    await frame();
    assert.match(override("#inserted"), /d5eaff/);
    sheet.deleteRule(1);
    await frame();
    await frame();
    assert.equal(override("#inserted"), undefined);
    assert.match(override("#target"), /f4f4f4/);
});

test("the fixture batches its own change hints and ignores other stylesheet writes", async (t) => {
    const {document, sheet, send, frame, override} = fixture(t);
    let hints = 0;
    document.addEventListener(changeEvent, () => { hints++; });
    send(true);
    sheet.cssRules[0].style.setProperty("background-color", "#ffaabb");
    sheet.cssRules[0].style.removeProperty("background-color");
    sheet.cssRules[0].style.setProperty("background-color", "#f5a623");
    document.querySelector("#unrelated").sheet.cssRules[0].style.setProperty("background-color", "#bbbbbb");
    await frame();
    await frame();
    assert.match(override("#target"), /f5a623/);
    assert.match(override("#other"), /dddddd/);
    assert.equal(hints, 1);
    await frame();
    assert.equal(hints, 1);
});

test("hints cannot activate the renderer and pending hints are discarded on disable", async (t) => {
    const {window, document, sheet, send, frame, override} = fixture(t);
    let hints = 0;
    document.addEventListener(changeEvent, () => { hints++; });
    sheet.cssRules[0].style.setProperty("background-color", "#abcdef");
    await frame();
    assert.equal(hints, 0);
    const sendPageHint = () => document.dispatchEvent(new window.CustomEvent(changeEvent, {detail: {activate: true}}));
    sendPageHint();
    await frame();
    assert.equal(window.DarkReader.isEnabled(), false);
    send(true);
    sheet.cssRules[0].style.setProperty("background-color", "#f5a623");
    await Promise.resolve();
    send(false);
    sendPageHint();
    await frame();
    assert.equal(override("#target"), undefined);
    assert.equal(sheet.cssRules[0].style.backgroundColor, "rgb(245, 166, 35)");
    send(true);
    sheet.cssRules[0].style.setProperty("background-color", "#d5eaff");
    await frame();
    await frame();
    assert.match(override("#target"), /d5eaff/);
});

test("page hints cannot send non-color declarations through the targeted refresh", async (t) => {
    const {window, document, sheet, send, frame, override} = fixture(t);
    const fetches = [];
    window.DarkReader.setFetchMethod((url) => {
        fetches.push(url);
        throw new Error("The CSSOM hint requested a resource");
    });
    send(true);
    const style = sheet.cssRules[0].style;
    style.setProperty("background-image", "url(http://localhost/unqualified-image.svg)");
    style.setProperty("background-color", "#f5a623");
    document.dispatchEvent(new window.CustomEvent(changeEvent, {
        detail: {stylesheet: document.querySelector("#unrelated"), url: "http://localhost/unqualified-image.svg"},
    }));
    await frame();
    await frame();
    assert.match(override("#target"), /f4f4f4/);
    assert.deepEqual(fetches, []);
    style.removeProperty("background-image");
    await frame();
    await frame();
    assert.match(override("#target"), /f5a623/);
});

test("a hint refreshes the validated live rules instead of a previously cached import", async (t) => {
    const {window, document, send, frame, override} = fixture(t);
    const source = document.querySelector("#site-cssom");
    const imported = ["#target { background-color: #d5eaff; }"];
    for (let index = 0; index < 32; index++) {
        imported.push(`#old-${index} { background-color: #dddddd; }`);
    }
    let fetches = 0;
    window.fetch = async () => {
        fetches++;
        return new globalThis.Response(imported.join("\n"), {headers: {"Content-Type": "text/css"}});
    };
    source.textContent = '@import url("/fixture-latest.css");';
    send(true);
    await frame();
    await frame();
    assert.match(override("#target"), /d5eaff/);

    source.textContent = "#target { background-color: #f4f4f4; color: #252525; }";
    await frame();
    await frame();
    source.sheet.cssRules[0].style.setProperty("background-color", "#f5a623");
    await frame();
    await frame();
    assert.match(override("#target"), /f5a623/);
    assert.equal(override("#old-31"), undefined);
    assert.equal(fetches, 1);
});

test("a normal stylesheet render invalidates the last CSSOM refresh snapshot", async (t) => {
    const {document, send, frame, override} = fixture(t);
    const source = document.querySelector("#site-cssom");
    const changeColor = () => source.sheet.cssRules[0].style.setProperty("background-color", "#f5a623");
    send(true);
    changeColor();
    await frame();
    await frame();
    assert.match(override("#target"), /f5a623/);

    source.textContent = "#target { background-color: #d5eaff; color: #252525; }";
    await frame();
    await frame();
    assert.match(override("#target"), /d5eaff/);
    changeColor();
    await frame();
    await frame();
    assert.match(override("#target"), /f5a623/);
});

test("a notification scheduling failure preserves the site's CSSOM return value", async (t) => {
    let fail = false;
    const {sheet, send, frame, override} = fixture(t, (window) => {
        const enqueue = window.queueMicrotask.bind(window);
        window.queueMicrotask = (callback) => {
            if (fail) {
                fail = false;
                throw new Error("The page scheduler rejected the notification");
            }
            enqueue(callback);
        };
    });
    send(true);
    fail = true;
    assert.equal(sheet.insertRule("#inserted { color: red; }", 1), 1);
    sheet.cssRules[0].style.setProperty("background-color", "#f5a623");
    await frame();
    await frame();
    assert.match(override("#target"), /f5a623/);
});

test("forged helper lifecycle events can only affect the page world's own wrappers", async (t) => {
    const {window, document, sheet, send, frame, override} = fixture(t);
    const original = window.CSSStyleSheet.prototype.insertRule;
    document.documentElement.dataset.darkreaderMode = "dynamic";
    document.dispatchEvent(new window.Event("website-renderer-cssom-start"));
    assert.notEqual(window.CSSStyleSheet.prototype.insertRule, original);
    sheet.cssRules[0].style.setProperty("background-color", "#f5a623");
    await frame();
    assert.equal(window.DarkReader.isEnabled(), false);
    assert.equal(override("#target"), undefined);

    document.dispatchEvent(new window.Event("website-renderer-cssom-stop"));
    assert.equal(window.CSSStyleSheet.prototype.insertRule, original);
    send(true);
    assert.notEqual(window.CSSStyleSheet.prototype.insertRule, original);
    document.dispatchEvent(new window.Event("website-renderer-cssom-stop"));
    assert.equal(window.CSSStyleSheet.prototype.insertRule, original);
    assert.equal(window.DarkReader.isEnabled(), true);
    assert.match(override("#target"), /f5a623/);
});

test("disable preserves a later website wrapper and retires the helper it captured", async (t) => {
    const {window, document, sheet, send} = fixture(t);
    let hints = 0;
    document.addEventListener(changeEvent, () => { hints++; });
    const proto = window.CSSStyleSheet.prototype;
    const original = proto.insertRule;
    const originalDelete = proto.deleteRule;
    send(true);
    assert.notEqual(proto.insertRule, original);
    const installed = proto.insertRule;
    const website = function (...args) { return installed.apply(this, args); };
    proto.insertRule = website;
    send(false);
    assert.equal(proto.insertRule, website);
    assert.equal(proto.deleteRule, originalDelete);
    sheet.insertRule("#later { color: red; }", 1);
    await Promise.resolve();
    assert.equal(hints, 0);
    send(true);
    sheet.insertRule("#again { color: red; }", 2);
    await Promise.resolve();
    assert.equal(hints, 1);
    send(false);
    assert.equal(proto.insertRule, website);
});
