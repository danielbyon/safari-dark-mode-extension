import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import test from "node:test";
import {JSDOM} from "jsdom";
import "../src/inline-style-lease.mjs";
import "../src/applied-effect.mjs";
import {readAdaptedRenderer} from "../scripts/adapted-renderer.mjs";

const {createAppliedEffect} = globalThis.WebsiteRenderer;
const renderer = process.env.RENDERER_UNDER_TEST
    ? await readFile(process.env.RENDERER_UNDER_TEST, "utf8")
    : (await readAdaptedRenderer()).toString("utf8");

function page(t, head = "", body = "", url = "http://localhost/fixture-csp.html") {
    const window = new JSDOM(`<!doctype html><html><head>${head}</head><body>${body}</body></html>`, {
        pretendToBeVisual: true,
        runScripts: "outside-only",
        url,
    }).window;
    // The fixtures use HTML only. jsdom omits these SVG interfaces.
    window.SVGStyleElement ??= class extends window.SVGElement {};
    window.SVGTextElement ??= class extends window.SVGElement {};
    t.after(() => window.close());
    window.eval(renderer);
    return {document: window.document, renderer: window.DarkReader, window};
}

const themeMeta = '<meta name="theme-color" content="#f4f4f4">';

test("static marker collisions retain their original nodes and contents across enable and disable", (t) => {
    const {document, renderer} = page(t, `
        <style class="darkreader darkreader--fallback" id="site-fallback">p { color: red; }</style>
        <style class="darkreader darkreader--user-agent" id="site-agent">p { color: blue; }</style>
        <script class="darkreader--proxy" id="site-script">void 0;</script>
    `);
    const siteNodes = [...document.head.children];
    const original = siteNodes.map((node) => node.outerHTML);
    const verifySiteNodes = () => {
        siteNodes.forEach((node, i) => {
            assert.equal(document.getElementById(node.id), node, node.id);
            assert.equal(node.outerHTML, original[i], node.id);
        });
    };
    renderer.enable();
    verifySiteNodes();
    assert.ok([...document.querySelectorAll("style")].some((node) => !siteNodes.includes(node)));
    renderer.disable();
    verifySiteNodes();
    assert.deepEqual([...document.head.children], siteNodes);
});

test("site instance metadata stays authored without preventing this renderer from starting", (t) => {
    const {document, renderer} = page(t, '<meta name="darkreader" content="site-sentinel" id="site-meta">');
    const authored = document.getElementById("site-meta");
    renderer.enable();
    assert.equal(document.documentElement.getAttribute("data-darkreader-mode"), "dynamic");
    renderer.disable();
    assert.deepEqual([...document.head.children], [authored]);
    assert.equal(authored.content, "site-sentinel");
});

test("a neighboring website sync marker stays authored when the source style is managed", (t) => {
    const {document, renderer} = page(t, `
        <style id="source">p { color: black; }</style>
        <style class="darkreader darkreader--sync" id="authored">p { color: red; }</style>
    `);
    const authored = document.getElementById("authored");
    const original = authored.sheet.cssRules[0].cssText;
    renderer.enable();
    assert.equal(authored.sheet.cssRules[0].cssText, original);
    renderer.disable();
    assert.equal(document.getElementById("authored"), authored);
    assert.equal(authored.sheet.cssRules[0].cssText, original);
});

test("shadow collision stays authored and pending shadow recovery cannot restore renderer styles after disable", async (t) => {
    const {document, renderer, window} = page(t, "", "<div id='host'></div><div id='empty'></div>");
    const root = document.getElementById("host").attachShadow({mode: "open"});
    const authored = document.createElement("style");
    authored.className = "darkreader darkreader--invert";
    authored.textContent = "p { color: red; }";
    root.append(authored);
    const empty = document.getElementById("empty").attachShadow({mode: "open"});

    renderer.enable();
    assert.ok(empty.children.length > 0);
    assert.equal(authored.textContent, "p { color: red; }");
    empty.replaceChildren();
    renderer.disable();
    await new Promise((resolve) => window.requestAnimationFrame(resolve));
    assert.deepEqual([...root.children], [authored]);
    assert.equal(empty.children.length, 0);
});

test("disable removes inline renderer contributions and preserves authored inline changes", (t) => {
    const {document, renderer} = page(t, "", '<p style="color: #fff" id="target">Text</p>');
    const target = document.getElementById("target");
    renderer.enable();
    assert.ok(target.hasAttribute("data-darkreader-inline-color"));
    target.style.color = "red";
    renderer.disable();
    assert.equal(target.style.color, "red");
    assert.equal(target.hasAttribute("data-darkreader-inline-color"), false);
    assert.equal(target.style.getPropertyValue("--darkreader-inline-color"), "");
});

test("an unchanged theme-color is restored after repeated enable and disable", (t) => {
    const {document, renderer} = page(t, themeMeta);
    const meta = document.querySelector('meta[name="theme-color"]');
    for (let i = 0; i < 2; i++) {
        renderer.enable();
        renderer.enable();
        assert.notEqual(meta.content, "#f4f4f4");
        renderer.disable();
        renderer.disable();
        assert.equal(meta.content, "#f4f4f4");
    }
    meta.content = "#ffd8a8";
    renderer.enable();
    renderer.disable();
    assert.equal(meta.content, "#ffd8a8");
});

for (const [description, mutate] of [
    ["website change", (meta) => { meta.content = "#ffd8a8"; return meta; }],
    ["website replacement", (meta) => {
        const replacement = meta.cloneNode();
        replacement.content = "#ffd8a8";
        meta.replaceWith(replacement);
        return replacement;
    }],
]) {
    test(`theme-color preserves a ${description} through disable`, (t) => {
        const {document, renderer} = page(t, themeMeta);
        const meta = document.querySelector('meta[name="theme-color"]');
        renderer.enable();
        const authored = mutate(meta);
        renderer.disable();
        assert.equal(document.querySelector('meta[name="theme-color"]'), authored);
        assert.equal(authored.content, "#ffd8a8");
    });
}

test("theme-color restores the latest authored baseline when enable writes again", (t) => {
    const {document, renderer} = page(t, themeMeta);
    const meta = document.querySelector('meta[name="theme-color"]');
    renderer.enable();
    meta.content = "#ffd8a8";
    renderer.enable({brightness: 88});
    assert.notEqual(meta.content, "#ffd8a8");
    renderer.disable();
    assert.equal(meta.content, "#ffd8a8");
});

test("theme-color keeps a website write even when it matches the renderer's value", (t) => {
    const {document, renderer} = page(t, themeMeta);
    const meta = document.querySelector('meta[name="theme-color"]');
    renderer.enable();
    const rendered = meta.content;
    meta.content = rendered;
    renderer.disable();
    assert.equal(meta.content, rendered);
});

test("theme-color removal stays removed and disabling before a late addition leaves it untouched", async (t) => {
    const {document, renderer, window} = page(t, themeMeta);
    const meta = document.querySelector('meta[name="theme-color"]');
    renderer.enable();
    meta.remove();
    renderer.disable();
    assert.equal(document.querySelector('meta[name="theme-color"]'), null);
    renderer.enable();
    const replacement = meta.cloneNode();
    replacement.content = "#ffee88";
    document.head.append(replacement);
    renderer.disable();
    await new Promise((resolve) => window.requestAnimationFrame(resolve));
    assert.equal(replacement.content, "#ffee88");
    assert.equal(document.querySelectorAll('meta[name="theme-color"]').length, 1);
});

test("theme-color added by the website during rendering keeps its identity and authored value", async (t) => {
    const {document, renderer, window} = page(t);
    renderer.enable();
    assert.equal(document.querySelector('meta[name="theme-color"]'), null);
    const meta = document.createElement("meta");
    meta.name = "theme-color";
    meta.content = "#ffeebb";
    document.head.append(meta);
    await new Promise((resolve) => window.requestAnimationFrame(resolve));
    assert.notEqual(meta.content, "#ffeebb");
    renderer.disable();
    assert.equal(document.querySelector('meta[name="theme-color"]'), meta);
    assert.equal(meta.content, "#ffeebb");
});

test("disable preserves a site change to the priority of a colliding inline property", (t) => {
    const {document, renderer} = page(t, "", '<p id="target" style="color: #fff; --darkreader-inline-color: red">Text</p>');
    const target = document.getElementById("target");
    const name = "--darkreader-inline-color";
    renderer.enable();
    const rendered = target.style.getPropertyValue(name);
    assert.notEqual(rendered, "red");
    target.style.setProperty(name, rendered, "important");
    renderer.disable();
    assert.equal(target.style.getPropertyValue(name), rendered);
    assert.equal(target.style.getPropertyPriority(name), "important");
});

test("disable removes a style attribute created solely for renderer declarations", (t) => {
    const {document, renderer} = page(t, "", '<p id="target" bgcolor="#fff">Text</p>');
    const target = document.getElementById("target");
    renderer.enable();
    assert.ok(target.style.getPropertyValue("--darkreader-inline-bgcolor"));
    renderer.disable();
    assert.equal(target.hasAttribute("style"), false);
    assert.equal(target.getAttribute("bgcolor"), "#fff");
});

function frame(window) {
    return new Promise((resolve) => window.requestAnimationFrame(resolve));
}

test("reattaches the owned style container with its original rules and accepts a later stylesheet", async (t) => {
    const {document, renderer, window} = page(
        t, "<style>p { color: #1234ab }</style>",
        '<div id="site" class="darkreader-style-container"></div><p>Example</p>',
        "http://www.bloomberg.com",
    );
    const site = document.getElementById("site");
    renderer.enable();
    const container = [...document.querySelectorAll(".darkreader-style-container")].find((node) => node !== site);
    const rules = () => [...container.querySelectorAll(".darkreader--sync")].flatMap((node) =>
        [...(node.sheet?.cssRules ?? [])].map((rule) => rule.cssText));
    assert.ok(rules().some((rule) => rule.includes("1234ab")));

    container.remove();
    await frame(window);
    assert.equal(container.parentNode, document.body);
    assert.ok(rules().some((rule) => rule.includes("1234ab")));

    const authored = document.createElement("style");
    authored.textContent = "p { background: #eefaff }";
    document.head.append(authored);
    await frame(window);
    assert.ok(rules().some((rule) => rule.includes("eefaff")));

    container.remove();
    renderer.disable();
    await frame(window);
    assert.equal(container.isConnected, false);
    assert.equal(document.getElementById("site"), site);
    assert.equal(authored.isConnected, true);
});

test("refreshes ordinary sheets after nested CSSOM insertion and deletion", async (t) => {
    const {document, renderer, window} = page(
        t,
        "<style id='ordinary'>@media screen { .probe { color: #123456; } }</style>",
        "<p class='probe'>Example</p>",
    );
    const sheet = document.getElementById("ordinary").sheet;
    const nested = sheet.cssRules[0];
    const generatedProbeRules = () => [...document.querySelectorAll(".darkreader--sync")]
        .flatMap((style) => [...(style.sheet?.cssRules ?? [])])
        .filter((rule) => rule.cssText.includes(".probe"))
        .map((rule) => rule.cssText)
        .join("\n");

    renderer.enable();
    assert.equal(typeof renderer.refreshStylesheets, "function");
    renderer.refreshStylesheets([sheet]);
    await frame(window);
    assert.match(generatedProbeRules(), /var\(--darkreader-text-123456/);
    nested.insertRule(".probe { background-color: #aabbcc; }", 0);
    renderer.refreshStylesheets([sheet]);
    await frame(window);
    assert.match(generatedProbeRules(), /background-color/);

    nested.deleteRule(0);
    renderer.refreshStylesheets([sheet]);
    await frame(window);
    assert.doesNotMatch(generatedProbeRules(), /background-color/);
    assert.equal(sheet.cssRules[0].cssRules.length, 1);
    renderer.disable();
});

test("refreshes adopted sheets after nested CSSOM insertion and deletion", async (t) => {
    const {document, renderer, window} = page(t, "", "<p class='probe'>Example</p>");
    const sheet = new window.CSSStyleSheet();
    sheet.insertRule("@media screen { .probe { color: #123456; } }");
    document.adoptedStyleSheets = [sheet];
    const nested = sheet.cssRules[0];
    const generatedProbeRules = () => [...(document.adoptedStyleSheets ?? [])]
        .filter((candidate) => candidate !== sheet)
        .flatMap((candidate) => [...(candidate.cssRules ?? [])])
        .filter((rule) => rule.cssText.includes(".probe"))
        .map((rule) => rule.cssText)
        .join("\n");

    renderer.enable();
    assert.equal(typeof renderer.refreshStylesheets, "function");
    renderer.refreshStylesheets([sheet]);
    await frame(window);
    assert.match(generatedProbeRules(), /var\(--darkreader-text-123456/);
    nested.insertRule(".probe { background-color: #aabbcc; }", 0);
    renderer.refreshStylesheets([sheet]);
    await frame(window);
    assert.match(generatedProbeRules(), /background-color/);

    nested.deleteRule(0);
    renderer.refreshStylesheets([sheet]);
    await frame(window);
    assert.doesNotMatch(generatedProbeRules(), /background-color/);
    assert.equal(sheet.cssRules[0].cssRules.length, 1);
    renderer.disable();
});

test("output suspension exposes authored appearance and restores renderer output", (t) => {
    const {document, renderer, window} = page(
        t,
        "<style id='website'>.probe { color: rgb(20, 30, 40); }</style>",
        "<p class='probe' style='background-color: rgb(250, 250, 250)'>Example</p>",
    );
    const websiteStyle = document.getElementById("website");
    const websiteSheet = websiteStyle.sheet;
    const authoredRules = [...websiteSheet.cssRules].map((rule) => rule.cssText);
    const target = document.querySelector(".probe");
    const marker = "data-darkreader-inline-bgcolor";
    const inlineProperty = "--darkreader-inline-bgcolor";
    const baselineColor = window.getComputedStyle(target).color;
    const effect = createAppliedEffect({document, renderer, isCurrent: () => true});
    const generatedNodes = () => [...document.querySelectorAll("*")].filter((node) =>
        renderer.outputOwnership.isOwnedNode(node));
    const transformedColor = window.getComputedStyle(target).color;

    assert.notEqual(transformedColor, baselineColor);
    assert.ok(generatedNodes().length > 0);
    assert.equal(target.hasAttribute(marker), true);

    let suspendedColor;
    assert.equal(effect.withOutputSuspended(() => {
        suspendedColor = window.getComputedStyle(target).color;
        assert.deepEqual(generatedNodes(), []);
        assert.equal(target.hasAttribute(marker), false);
        assert.equal(target.style.getPropertyValue(inlineProperty), "");
        return "measured";
    }), "measured");

    assert.equal(suspendedColor, baselineColor);
    assert.notEqual(window.getComputedStyle(target).color, baselineColor);
    assert.ok(generatedNodes().length > 0);
    assert.equal(target.hasAttribute(marker), true);
    assert.equal(target.style.getPropertyValue(inlineProperty) !== "", true);
    assert.equal(document.getElementById("website"), websiteStyle);
    assert.equal(websiteStyle.sheet, websiteSheet);
    assert.deepEqual([...websiteSheet.cssRules].map((rule) => rule.cssText), authoredRules);
    effect.dispose();
});

test("restores a detached site element, then renders it again on reinsertion", async (t) => {
    const {document, renderer, window} = page(t, "", '<main><p style="color: #555">Text</p></main>');
    const host = document.querySelector("main");
    const element = host.firstElementChild;
    const marker = "data-darkreader-inline-color";
    const property = "--darkreader-inline-color";
    renderer.enable();
    assert.equal(element.hasAttribute(marker), true);

    element.remove();
    await frame(window);
    assert.equal(element.hasAttribute(marker), false);
    assert.equal(element.style.getPropertyValue(property), "");
    element.style.color = "red";
    host.append(element);
    await frame(window);
    assert.equal(element.hasAttribute(marker), true);

    element.remove();
    renderer.disable();
    await frame(window);
    assert.equal(element.hasAttribute(marker), false);
    assert.equal(element.style.getPropertyValue(property), "");
    assert.equal(element.style.color, "red");
});

test("disable cancels a queued inline update and leaves the authored color", async (t) => {
    const {document, renderer, window} = page(t, "", '<p style="color: #555">Text</p>');
    const element = document.querySelector("p");
    const marker = "data-darkreader-inline-color";
    renderer.enable();
    assert.equal(element.hasAttribute(marker), true);
    element.style.color = "red";
    await Promise.resolve();
    element.style.color = "blue";
    await Promise.resolve();
    renderer.disable();
    await frame(window);
    assert.equal(element.hasAttribute(marker), false);
    assert.equal(element.style.getPropertyValue("--darkreader-inline-color"), "");
    assert.equal(element.style.color, "blue");
});

test("preserves generated rules when the owned container is reinserted before observation", async (t) => {
    const {document, renderer, window} = page(t, "<style>p { color: #1234ab }</style>", "<p>Example</p>", "http://www.bloomberg.com");
    renderer.enable();
    const container = document.querySelector(".darkreader-style-container");
    const sync = container.querySelector(".darkreader--sync");
    const original = sync.sheet.cssRules[0].cssText;
    container.remove();
    document.body.append(container);
    await frame(window);
    assert.equal(sync.sheet.cssRules[0]?.cssText, original);
    renderer.disable();
    assert.equal(container.isConnected, false);
});

test("moves the owned style container to a replacement body without waiting for another stylesheet", async (t) => {
    const {document, renderer, window} = page(t, "<style>p { color: #1234ab }</style>", "<p>Example</p>", "http://www.bloomberg.com");
    renderer.enable();
    const container = document.querySelector(".darkreader-style-container");
    const sync = container.querySelector(".darkreader--sync");
    const original = sync.sheet.cssRules[0].cssText;
    const replacement = document.createElement("body");
    document.body.replaceWith(replacement);
    await frame(window);
    assert.equal(container.parentNode, replacement);
    assert.equal(sync.sheet.cssRules[0]?.cssText, original);
    renderer.disable();
    assert.equal(container.isConnected, false);
    assert.equal(document.body, replacement);
});

test("renders inline styles again when the site reinserts a previously discovered shadow host", async (t) => {
    const {document, renderer, window} = page(t);
    renderer.enable();
    const host = document.createElement("section");
    const root = host.attachShadow({mode: "open"});
    root.innerHTML = '<p style="color: #555">Text</p>';
    const element = root.querySelector("p");
    const marker = "data-darkreader-inline-color";
    document.body.append(host);
    await frame(window);
    assert.equal(element.hasAttribute(marker), true);

    host.remove();
    await frame(window);
    assert.equal(element.hasAttribute(marker), false);
    document.body.append(host);
    await frame(window);
    assert.equal(element.hasAttribute(marker), true);
    renderer.disable();
    assert.equal(element.hasAttribute(marker), false);
    assert.equal(element.style.color, "rgb(85, 85, 85)");
});

async function holdInlineImageRequest(renderer, window) {
    let failRequest;
    const requested = new Promise((resolve) => {
        window.fetch = (url) => {
            const failure = new Error("Simulated image load failure");
            if (failRequest) {
                return Promise.reject(failure);
            }
            return new Promise((_resolve, reject) => {
                failRequest = () => reject(failure);
                resolve(url);
            });
        };
    });
    const body = window.document.body;
    body.style.backgroundImage = 'url("/pending.png")';
    renderer.enable();
    assert.equal(await requested, "http://localhost/pending.png");
    return {body, failRequest};
}

test("drops a pending inline image result after the site detaches and edits the body", {timeout: 3000}, async (t) => {
    const {document, renderer, window} = page(t);
    const {body, failRequest} = await holdInlineImageRequest(renderer, window);

    body.remove();
    await frame(window);
    body.style.backgroundImage = "none";
    document.documentElement.append(body);
    await frame(window);
    const property = "--darkreader-inline-bgimage";
    assert.equal(body.style.getPropertyValue(property), "none");

    failRequest();
    await frame(window);
    await frame(window);
    assert.equal(body.style.getPropertyValue(property), "none");
    renderer.disable();
    assert.equal(body.style.getPropertyValue(property), "");
});


test("drops a pending inline image result released after disable", {timeout: 3000}, async (t) => {
    const {renderer, window} = page(t);
    const {body, failRequest} = await holdInlineImageRequest(renderer, window);
    renderer.disable();
    failRequest();
    await frame(window);
    await frame(window);

    assert.equal(body.hasAttribute("data-darkreader-inline-bgimage"), false);
    assert.equal(body.style.getPropertyValue("--darkreader-inline-bgimage"), "");
    assert.equal(body.style.backgroundImage, 'url("/pending.png")');
});

test("renders an image-only body after the first request finishes while the body is detached", {timeout: 3000}, async (t) => {
    const {document, renderer, window} = page(t);
    const {body, failRequest} = await holdInlineImageRequest(renderer, window);
    body.remove();
    await frame(window);
    failRequest();
    await frame(window);
    await frame(window);
    document.documentElement.append(body);
    await frame(window);
    await frame(window);

    assert.match(body.style.getPropertyValue("--darkreader-inline-bgimage"), /pending\.png/);
    renderer.disable();
    assert.equal(body.style.getPropertyValue("--darkreader-inline-bgimage"), "");
});
