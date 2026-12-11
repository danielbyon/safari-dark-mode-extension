import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import test from "node:test";
import {JSDOM} from "jsdom";
import {NativeAppearanceMonitor} from "../../Experiments/PreferenceContracts/Web/src/native-appearance-monitor.ts";
import {createRendererResourceLoader, DocumentReceiver} from "../../Experiments/PreferenceContracts/Web/src/receiver.ts";
import "../src/inline-style-lease.mjs";
import "../src/applied-effect.mjs";
import "../src/appearance-renderer.mjs";
import {readAdaptedRenderer} from "../scripts/adapted-renderer.mjs";

const {createAppliedEffect} = globalThis.WebsiteRenderer;
const renderer = process.env.RENDERER_UNDER_TEST
    ? await readFile(process.env.RENDERER_UNDER_TEST, "utf8")
    : (await readAdaptedRenderer()).toString("utf8");
const inlineStyleBridge = await readFile(new URL("../main-world/inline-style-bridge.js", import.meta.url), "utf8");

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
    window.WebsiteRenderer = globalThis.WebsiteRenderer;
    return {document: window.document, renderer: window.DarkReader, window};
}

const themeMeta = '<meta name="theme-color" content="#f4f4f4">';

test("an eligible preview reaches the maintained renderer and keeps its authority and resource scope", async (t) => {
    const url = "https://appearance.example/article";
    const {document, renderer, window} = page(t, "", "<article><a href='#next'>Next</a><div class='compatibility-banner'>Banner</div></article>", url);
    const originalEnable = renderer.enable.bind(renderer);
    let appliedTheme;
    let appliedFixes;
    renderer.enable = (theme, fixes) => {
        appliedTheme = theme;
        appliedFixes = fixes;
        return originalEnable(theme, fixes);
    };
    const authority = {
        grant: "granted",
        paused: false,
        access: {status: "valid", evidence: {validity: {kind: "nonExpiring"}}},
        nativeAppearance: "light",
        topDocument: "top",
        navigation: 0,
        topLevelURL: url,
        editor: "appearance-editor",
    };
    const recipient = {
        profile: "normal",
        privateBrowsing: false,
        tab: 1,
        frame: 1,
        document: "article",
        connection: "appearance-renderer",
    };
    const appearance = {
        mode: "palette",
        theme: "ocean",
        background: "#102030",
        text: "#e0f4ff",
        link: "#62d2ed",
        brightness: 120,
        contrast: 80,
        saturation: 160,
        warmth: 10,
        imageDimming: 0,
    };
    let context;
    let resourceLoader;
    let compatibilityLookups = 0;
    const receiver = new DocumentReceiver(
        recipient,
        () => authority,
        () => 1,
        (_effect, resolved, appliedContext) => {
            context = appliedContext;
            resourceLoader = context.createResourceLoader({granted: () => false});
            return globalThis.WebsiteRenderer.createAppearanceEffect({
                document,
                renderer,
                appearance: resolved,
                url: context.url,
                isCurrent: context.isCurrent,
                resourceLoader,
                compatibilityFixesForURL: (address) => {
                    compatibilityLookups += 1;
                    assert.equal(address, url);
                    return {
                        version: "fixture-v1",
                        css: ".compatibility-banner { color: #102030 !important; }",
                    };
                },
            });
        },
        () => {},
    );
    t.after(() => receiver.disconnect());

    assert.equal(receiver.deliver({
        recipient,
        revision: 1,
        generation: 1,
        topDocument: "top",
        topLevelURL: url,
        navigation: 0,
        policy: {active: false, useMyTheme: true, preview: true},
        editor: "appearance-editor",
        appearance,
    }), true);
    assert.equal(context.effect, "preview");
    assert.equal(context.url, url);
    assert.equal(context.isCurrent(), true);
    assert.equal(compatibilityLookups, 1);
    assert.equal(appliedTheme?.brightness, 120);
    assert.equal(appliedTheme?.contrast, 80);
    assert.equal(appliedTheme?.saturation, 160);
    assert.equal(appliedTheme?.sepia, 10);
    assert.doesNotMatch(appliedFixes?.css ?? "", /saturate\(160%\)/);
    assert.equal(window.getComputedStyle(document.querySelector(".compatibility-banner")).color, "rgb(16, 32, 48)");
    assert.equal(await resourceLoader.authorize({url: "https://assets.example/chart.css", responseType: "text"}), false);

    authority.nativeAppearance = "dark";
    assert.equal(receiver.deliver({
        recipient,
        revision: 2,
        generation: 2,
        topDocument: "top",
        topLevelURL: url,
        navigation: 0,
        policy: {active: true, useMyTheme: false, preview: true},
        editor: "appearance-editor",
        appearance,
    }), true);
    assert.equal(context.effect, "preview");
    assert.equal(context.isCurrent(), true);
    assert.equal(compatibilityLookups, 2);
    assert.ok(document.querySelector("style.darkreader"));

    authority.paused = true;
    assert.equal(context.isCurrent(), false);
    receiver.refresh();
    await frame(window);
    assert.equal(document.querySelector("style.darkreader"), null);
});

test("permission, invalid access, unknown access, and Pause Everywhere block preview effects", (t) => {
    const url = "https://appearance.example/article";
    const recipient = {
        profile: "normal",
        privateBrowsing: false,
        tab: 1,
        frame: 1,
        document: "article",
        connection: "fix-denial",
    };
    const validAuthority = {
        grant: "granted",
        paused: false,
        access: {status: "valid", evidence: {validity: {kind: "nonExpiring"}}},
        nativeAppearance: "light",
        topDocument: "top",
        navigation: 0,
        topLevelURL: url,
        editor: "appearance-editor",
    };
    const appearance = {
        mode: "palette", theme: "ocean", background: "#102030", text: "#e0f4ff", link: "#62d2ed",
        brightness: 100, contrast: 100, saturation: 100, warmth: 0, imageDimming: 0,
    };
    const denials = [
        ["permission", {grant: "denied"}],
        ["inactive access", {access: {status: "inactive"}}],
        ["expired access", {access: {status: "valid", evidence: {validity: {kind: "finite", validUntil: 0}}}}],
        ["unknown access", {access: {status: "unknown"}}],
        ["pause", {paused: true}],
    ];

    for (const [name, denial] of denials) {
        let applyCalls = 0;
        const authority = {...validAuthority, ...denial};
        const receiver = new DocumentReceiver(
            recipient,
            () => authority,
            () => 1,
            () => {
                applyCalls += 1;
                return () => {};
            },
            () => {},
        );
        t.after(() => receiver.disconnect());
        receiver.deliver({
            recipient,
            revision: 1,
            generation: 1,
            topDocument: "top",
            topLevelURL: url,
            navigation: 0,
            policy: {active: false, useMyTheme: true, preview: true},
            editor: "appearance-editor",
            appearance,
        });
        assert.equal(applyCalls, 0, name);
    }
});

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

test("denied same-origin images and imported stylesheets keep site-authored styling", async (t) => {
    const sourceURL = "http://localhost/private.png";
    const stylesheetURL = "http://localhost/private.css";
    const authored = `url("${sourceURL}")`;
    const {document, renderer, window} = page(t, `
        <style>@import url("${stylesheetURL}"); p { color: red; }</style>
    `);
    const body = document.body;
    body.style.backgroundImage = authored;
    const authority = {
        grant: "granted",
        paused: false,
        access: {status: "valid", evidence: {validity: {kind: "nonExpiring"}}},
        nativeAppearance: "light",
        topDocument: "top",
        navigation: 0,
        topLevelURL: window.location.href,
    };
    const recipient = {
        profile: "normal",
        privateBrowsing: false,
        tab: 1,
        frame: 1,
        document: "child",
        connection: "resource-denial",
    };
    let transportCalls = 0;
    let pageFetches = 0;
    const authorizationChecks = [];
    let receiver;
    window.fetch = async () => {
        pageFetches++;
        throw new Error("The renderer must not bypass the resource loader");
    };
    receiver = new DocumentReceiver(
        recipient,
        () => authority,
        () => 1,
        () => createAppliedEffect({
            document,
            renderer,
            resourceLoader: createRendererResourceLoader(receiver, {
                granted: (url) => {
                    authorizationChecks.push(url);
                    return false;
                },
                fetch: async () => {
                    transportCalls++;
                    throw new Error("Denied resources must not reach transport");
                },
            }),
            isCurrent: () => true,
        }),
        () => {},
    );
    assert.equal(receiver.deliver({
        recipient,
        revision: 1,
        generation: 1,
        topDocument: "top",
        topLevelURL: window.location.href,
        navigation: 0,
        policy: {active: true, useMyTheme: false, preview: false},
    }), true);
    await frame(window);
    await frame(window);

    const rendererText = [...document.querySelectorAll("style")]
        .filter((node) => node.classList.contains("darkreader"))
        .map((node) => node.textContent)
        .join("\n");
    const rendererInlineText = [...document.querySelectorAll("*")].flatMap((element) =>
        Array.from({length: element.style.length}, (_, index) => element.style.item(index))
            .filter((name) => name.startsWith("--darkreader-"))
            .map((name) => element.style.getPropertyValue(name))
    ).join("\n");

    assert.ok(authorizationChecks.includes(sourceURL));
    assert.ok(authorizationChecks.includes(stylesheetURL));
    assert.equal(transportCalls, 0);
    assert.equal(pageFetches, 0);
    assert.equal(body.style.getPropertyValue("--darkreader-inline-bgimage"), "");
    assert.equal(body.hasAttribute("data-darkreader-inline-bgimage"), false);
    assert.doesNotMatch(`${rendererText}\n${rendererInlineText}`, /localhost\/private\.png/);
    assert.equal(body.style.backgroundImage, authored);
    receiver.disconnect();
    assert.equal(body.style.backgroundImage, authored);
});

test("stylesheet transport failure leaves page-authored CSS untouched", async (t) => {
    const stylesheetURL = "http://localhost/unavailable.css";
    const {document, renderer, window} = page(t, `
        <style>@import url("${stylesheetURL}"); p { color: red; }</style>
    `);
    const sourceStyle = document.querySelector("style");
    const authoredText = sourceStyle.textContent;
    const authority = {
        grant: "granted",
        paused: false,
        access: {status: "valid", evidence: {validity: {kind: "nonExpiring"}}},
        nativeAppearance: "light",
        topDocument: "top",
        navigation: 0,
        topLevelURL: window.location.href,
    };
    const recipient = {
        profile: "normal",
        privateBrowsing: false,
        tab: 1,
        frame: 1,
        document: "transport-failure",
        connection: "transport-failure",
    };
    let receiver;
    const authorizationChecks = [];
    let transportCalls = 0;
    let pageFetches = 0;
    window.fetch = async () => {
        pageFetches++;
        throw new Error("The renderer must not bypass the resource loader");
    };
    receiver = new DocumentReceiver(
        recipient,
        () => authority,
        () => 1,
        () => createAppliedEffect({
            document,
            renderer,
            resourceLoader: createRendererResourceLoader(receiver, {
                granted: (url) => {
                    authorizationChecks.push(url);
                    return true;
                },
                fetch: async () => {
                    transportCalls++;
                    throw new Error("The authorized stylesheet transport failed");
                },
            }),
            isCurrent: () => true,
        }),
        () => {},
    );
    t.after(() => receiver?.disconnect());
    assert.equal(receiver.deliver({
        recipient,
        revision: 1,
        generation: 1,
        topDocument: "top",
        topLevelURL: window.location.href,
        navigation: 0,
        policy: {active: true, useMyTheme: false, preview: false},
    }), true);
    await frame(window);
    await frame(window);

    assert.ok(authorizationChecks.includes(stylesheetURL));
    assert.equal(transportCalls, 1);
    assert.equal(pageFetches, 0);
    assert.equal(sourceStyle.textContent, authoredText);
    assert.ok(document.documentElement.contains(sourceStyle));
});

test("remote font-face declarations stay in site CSS and do not enter renderer output", async (t) => {
    const fontURL = "https://fonts.example/private.woff2";
    const {document, renderer, window} = page(t, `
        <style>@font-face { font-family: private-font; src: url("${fontURL}") format("woff2"); }</style>
    `, '<p style="font-family: private-font">site text</p>');
    const authoredStyle = document.querySelector("style");
    const authoredText = authoredStyle.textContent;
    let fetches = 0;
    window.fetch = async () => {
        fetches++;
        throw new Error("The renderer must not fetch an unprocessed font URL");
    };

    renderer.enable();
    await frame(window);
    await frame(window);

    const rendererText = [...document.querySelectorAll("style.darkreader")]
        .map((node) => node.textContent)
        .join("\n");
    assert.equal(authoredStyle.textContent, authoredText);
    assert.doesNotMatch(rendererText, /fonts\.example\/private\.woff2/);
    assert.equal(fetches, 0);

    renderer.disable();
    assert.equal(authoredStyle.textContent, authoredText);
});

test("remote image transport failure leaves authored CSS and avoids page fetch fallback", async (t) => {
    const imageURL = "https://images.example/background.png";
    const {document, renderer, window} = page(t, `
        <style>.photo { background-image: url("${imageURL}"); }</style>
    `, '<div class="photo">site content</div>');
    const sourceStyle = document.querySelector("style");
    const authoredText = sourceStyle.textContent;
    const authority = {
        grant: "granted",
        paused: false,
        access: {status: "valid", evidence: {validity: {kind: "nonExpiring"}}},
        nativeAppearance: "light",
        topDocument: "top",
        navigation: 0,
        topLevelURL: window.location.href,
    };
    const recipient = {
        profile: "normal",
        privateBrowsing: false,
        tab: 1,
        frame: 1,
        document: "image-transport-failure",
        connection: "image-transport-failure",
    };
    let receiver;
    const authorizationChecks = [];
    let transportCalls = 0;
    let pageFetches = 0;
    window.fetch = async () => {
        pageFetches++;
        throw new Error("The renderer must not bypass the resource loader");
    };
    receiver = new DocumentReceiver(
        recipient,
        () => authority,
        () => 1,
        () => createAppliedEffect({
            document,
            renderer,
            resourceLoader: createRendererResourceLoader(receiver, {
                granted: (url) => {
                    authorizationChecks.push(url);
                    return true;
                },
                fetch: async () => {
                    transportCalls++;
                    throw new Error("The authorized image transport failed");
                },
            }),
            isCurrent: () => true,
        }),
        () => {},
    );
    t.after(() => receiver?.disconnect());
    assert.equal(receiver.deliver({
        recipient,
        revision: 1,
        generation: 1,
        topDocument: "top",
        topLevelURL: window.location.href,
        navigation: 0,
        policy: {active: true, useMyTheme: false, preview: false},
    }), true);

    await frame(window);
    await frame(window);
    await frame(window);
    await frame(window);

    assert.ok(authorizationChecks.includes(imageURL));
    assert.equal(transportCalls, 1);
    assert.equal(pageFetches, 0);
    assert.equal(sourceStyle.textContent, authoredText);
    assert.ok(document.documentElement.contains(sourceStyle));
});

/** Starts a renderer whose receiver denies every resource and counts transport attempts. */
function connectDenyingResourceReceiver(t, {document, renderer, window, id}) {
    const authority = {
        grant: "granted",
        paused: false,
        access: {status: "valid", evidence: {validity: {kind: "nonExpiring"}}},
        nativeAppearance: "light",
        topDocument: "top",
        navigation: 0,
        topLevelURL: window.location.href,
    };
    const recipient = {
        profile: "normal",
        privateBrowsing: false,
        tab: 1,
        frame: 1,
        document: id,
        connection: id,
    };
    let receiver;
    let transportCalls = 0;
    let pageFetches = 0;
    window.fetch = async () => {
        pageFetches++;
        throw new Error("The renderer must not bypass the resource loader");
    };
    receiver = new DocumentReceiver(
        recipient,
        () => authority,
        () => 1,
        () => createAppliedEffect({
            document,
            renderer,
            resourceLoader: createRendererResourceLoader(receiver, {
                granted: async () => false,
                fetch: async () => {
                    transportCalls++;
                    throw new Error("Denied resources must not reach transport");
                },
            }),
            isCurrent: () => true,
        }),
        () => {},
    );
    t.after(() => receiver?.disconnect());
    assert.equal(receiver.deliver({
        recipient,
        revision: 1,
        generation: 1,
        topDocument: "top",
        topLevelURL: window.location.href,
        navigation: 0,
        policy: {active: true, useMyTheme: false, preview: false},
    }), true);
    return {
        get transportCalls() { return transportCalls; },
        get pageFetches() { return pageFetches; },
    };
}

function getRendererOwnedOutput(document) {
    const rendererText = [...document.querySelectorAll("style.darkreader")]
        .flatMap((node) => [
            node.textContent,
            ...Array.from(node.sheet?.cssRules ?? [], (rule) => rule.cssText),
        ])
        .join("\n");
    const inlineText = [...document.querySelectorAll("*")].flatMap((element) =>
        Array.from({length: element.style.length}, (_, index) => element.style.item(index))
            .filter((name) => name.startsWith("--darkreader-"))
            .map((name) => element.style.getPropertyValue(name))
    ).join("\n");
    return `${rendererText}\n${inlineText}`;
}

test("renderer-owned output collection sees CSSOM-inserted stylesheet rules", async (t) => {
    const {document, renderer, window} = page(t, "<style>body { color: #123456; }</style>");
    renderer.enable();

    for (let attempt = 0; attempt < 6; attempt++) await frame(window);

    const insertedRule = [...document.querySelectorAll("style.darkreader")]
        .flatMap((style) => Array.from(style.sheet?.cssRules ?? [], (rule) => ({style, rule})))
        .find(({style, rule}) => rule.cssText && !style.textContent.includes(rule.cssText));

    assert.ok(insertedRule, "the renderer should insert a stylesheet rule through CSSOM");
    assert.ok(getRendererOwnedOutput(document).includes(insertedRule.rule.cssText));
});

test("a variable-dependent gradient cannot carry an unauthorized image URL into renderer output", async (t) => {
    const imageURL = "https://images.example/mixed-gradient.png";
    const {document, renderer, window} = page(t, `
        <style>:root { --foreground: #343434; }</style>
    `);
    const authoredValue = `linear-gradient(var(--foreground), white), url("${imageURL}")`;
    document.body.style.setProperty("background-image", authoredValue);
    const colorOnly = document.createElement("div");
    colorOnly.style.setProperty("color", "var(--foreground)");
    document.body.append(colorOnly);
    const sourceStyle = document.querySelector("style");
    const authoredStyleText = sourceStyle.textContent;
    const denied = connectDenyingResourceReceiver(t, {document, renderer, window, id: "mixed-gradient-denial"});

    for (let attempt = 0; attempt < 6; attempt++) await frame(window);

    const rendererOutput = getRendererOwnedOutput(document);
    assert.equal(rendererOutput.includes(imageURL), false);
    assert.equal(denied.transportCalls, 0);
    assert.equal(denied.pageFetches, 0);
    assert.ok(colorOnly.style.getPropertyValue("--darkreader-inline-color"));
    assert.equal(sourceStyle.textContent, authoredStyleText);
    assert.equal(document.body.style.getPropertyValue("background-image"), authoredValue);
});

test("resource fallbacks and wrapped image variables cannot expose denied URLs", async (t) => {
    const fallbackURL = "https://images.example/fallback.png";
    const wrappedURL = "https://images.example/wrapped-variable.png";
    const {document, renderer, window} = page(t, `
        <style>:root { --renderer-image: url("${wrappedURL}"); }</style>
    `);
    const fallback = document.body;
    const fallbackValue = `var(--missing-image, url("${fallbackURL}"))`;
    fallback.style.setProperty("background-image", fallbackValue);
    const wrapped = document.createElement("div");
    wrapped.style.setProperty("background-image", "var(--renderer-image)");
    document.body.append(wrapped);
    const denied = connectDenyingResourceReceiver(t, {document, renderer, window, id: "variable-fallback-denial"});

    for (let attempt = 0; attempt < 6; attempt++) await frame(window);

    const output = getRendererOwnedOutput(document);
    assert.equal(output.includes(fallbackURL), false);
    assert.equal(output.includes(wrappedURL), false);
    assert.equal(denied.transportCalls, 0);
    assert.equal(denied.pageFetches, 0);
    assert.equal(fallback.style.getPropertyValue("background-image"), fallbackValue);
    assert.equal(wrapped.style.getPropertyValue("background-image"), "var(--renderer-image)");
});

test("a site variable cannot shadow a denied renderer image variable", async (t) => {
    const imageURL = "https://images.example/shadowed-renderer-variable.png";
    const {document, renderer, window} = page(t, `
        <style>:root {
            --renderer-image: url("${imageURL}");
            --darkreader-bgimg--renderer-image: url("${imageURL}");
        }</style>
    `);
    const authoredValue = "var(--renderer-image)";
    document.body.style.setProperty("background-image", authoredValue);
    const sourceStyle = document.querySelector("style");
    const authoredStyleText = sourceStyle.textContent;
    const denied = connectDenyingResourceReceiver(t, {document, renderer, window, id: "shadowed-image-variable-denial"});

    for (let attempt = 0; attempt < 6; attempt++) await frame(window);

    const rendererOutput = getRendererOwnedOutput(document);
    assert.equal(rendererOutput.includes(imageURL), false);
    assert.doesNotMatch(rendererOutput, /var\(--darkreader-bgimg--renderer-image/);
    assert.equal(denied.transportCalls, 0);
    assert.equal(denied.pageFetches, 0);
    assert.equal(sourceStyle.textContent, authoredStyleText);
    assert.equal(document.body.style.getPropertyValue("background-image"), authoredValue);
});

test("CSSOM-supported image-set string URLs remain behind resource authorization", async (t) => {
    const imageURL = "https://images.example/image-set.png";
    const {document, renderer, window} = page(t);
    const imageSetValue = `image-set("${imageURL}" 1x, url("data:image/png;base64,AA==") 2x)`;
    const imageSet = document.createElement("style");
    imageSet.textContent = `body { background-image: ${imageSetValue}; }`;
    const authoredImageSetStyle = imageSet.textContent;
    document.head.append(imageSet);
    assert.match(imageSet.sheet.cssRules[0].style.getPropertyValue("background-image"), /image-set\(url\(/);
    const denied = connectDenyingResourceReceiver(t, {document, renderer, window, id: "image-set-denial"});

    for (let attempt = 0; attempt < 6; attempt++) await frame(window);

    assert.equal(getRendererOwnedOutput(document).includes(imageURL), false);
    assert.equal(denied.transportCalls, 0);
    assert.equal(denied.pageFetches, 0);
    assert.equal(imageSet.textContent, authoredImageSetStyle);
    assert.match(imageSet.sheet.cssRules[0].style.getPropertyValue("background-image"), /image-set\(url\(/);
});

test("revoking a nested stylesheet grant during its import drops its renderer output", async (t) => {
    const outerURL = "http://localhost/outer.css";
    const nestedURL = "https://cdn.example/nested.css";
    const {document, renderer, window} = page(t,
        `<style>@import url("${outerURL}"); p { color: red; }</style>`,
        '<p id="revocation-sentinel">site text</p>');
    const authority = {
        grant: "granted",
        paused: false,
        access: {status: "valid", evidence: {validity: {kind: "nonExpiring"}}},
        nativeAppearance: "light",
        topDocument: "top",
        navigation: 0,
        topLevelURL: window.location.href,
    };
    const recipient = {
        profile: "normal",
        privateBrowsing: false,
        tab: 1,
        frame: 1,
        document: "nested-revocation",
        connection: "nested-revocation",
    };
    let receiver;
    let nestedAllowed = true;
    let nestedSignal;
    let nestedResponseFinished = false;
    let nestedChecksAfterResponse = 0;
    let markNestedGrantRechecked;
    let markNestedStarted;
    let finishNestedResponse;
    const requests = [];
    const authorizationChecks = [];
    const nestedStarted = new Promise((resolve) => { markNestedStarted = resolve; });
    const nestedGrantRechecked = new Promise((resolve) => { markNestedGrantRechecked = resolve; });
    const nestedResponse = new Promise((resolve) => { finishNestedResponse = resolve; });
    window.fetch = async () => {
        throw new Error("The renderer must not bypass the resource loader");
    };
    receiver = new DocumentReceiver(
        recipient,
        () => authority,
        () => 1,
        () => createAppliedEffect({
            document,
            renderer,
            resourceLoader: createRendererResourceLoader(receiver, {
                granted: (url) => {
                    authorizationChecks.push(url);
                    const isNestedOrigin = new URL(url).origin === new URL(nestedURL).origin;
                    if (nestedResponseFinished && isNestedOrigin) {
                        nestedChecksAfterResponse++;
                        markNestedGrantRechecked();
                    }
                    return !isNestedOrigin || nestedAllowed;
                },
                fetch: async (url, options) => {
                    requests.push(url);
                    const path = new URL(url).pathname;
                    if (path === "/outer.css") {
                        return new globalThis.Response(
                            `@import url("${nestedURL}");`,
                            {status: 200, headers: {"Content-Type": "text/css"}},
                        );
                    }
                    if (path === "/nested.css") {
                        nestedSignal = options.signal;
                        markNestedStarted();
                        return nestedResponse;
                    }
                    throw new Error(`Unexpected stylesheet URL: ${url}`);
                },
            }),
            isCurrent: () => true,
        }),
        () => {},
    );
    t.after(() => receiver?.disconnect());
    assert.equal(receiver.deliver({
        recipient,
        revision: 1,
        generation: 1,
        topDocument: "top",
        topLevelURL: window.location.href,
        navigation: 0,
        policy: {active: true, useMyTheme: false, preview: false},
    }), true);

    await frame(window);
    await frame(window);
    let nestedStartTimer;
    const nestedDidStart = await Promise.race([
        nestedStarted.then(() => true),
        new Promise((resolve) => {
            nestedStartTimer = window.setTimeout(() => resolve(false), 1000);
        }),
    ]);
    window.clearTimeout(nestedStartTimer);
    assert.equal(
        nestedDidStart,
        true,
        `Nested import did not start; requests: ${requests.join(", ")}; grants: ${authorizationChecks.join(", ")}`,
    );
    nestedAllowed = false;
    assert.equal(nestedSignal.aborted, false);
    await frame(window);
    await frame(window);
    nestedResponseFinished = true;
    finishNestedResponse(new globalThis.Response(".revocation-sentinel { color: rgb(11, 23, 37); }", {
        status: 200,
        headers: {"Content-Type": "text/css"},
    }));
    let grantRecheckTimer;
    const nestedWasRechecked = await Promise.race([
        nestedGrantRechecked.then(() => true),
        new Promise((resolve) => {
            grantRecheckTimer = window.setTimeout(() => resolve(false), 1000);
        }),
    ]);
    window.clearTimeout(grantRecheckTimer);
    assert.equal(
        nestedWasRechecked,
        true,
        `The active nested import rechecks its grant after the response arrives; requests: ${requests.join(", ")}; grants: ${authorizationChecks.join(", ")}`,
    );
    await frame(window);
    await frame(window);

    const rendererText = [...document.querySelectorAll("style.darkreader")]
        .map((node) => node.textContent)
        .join("\n");
    assert.ok(nestedChecksAfterResponse > 0, "the active operation rechecks the nested grant before delivery");
    assert.doesNotMatch(rendererText, /revocation-sentinel/);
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

test("bridge retirement disposes the renderer before later website inline writes", (t) => {
    const {document, renderer, window} = page(t, "", "<p id='target' style='color: #fff'>Text</p>");
    window.eval(inlineStyleBridge);
    const target = document.getElementById("target");
    const effect = createAppliedEffect({document, renderer, isCurrent: () => true});
    const property = "--darkreader-inline-color";
    assert.equal(target.hasAttribute("data-darkreader-inline-color"), true);

    document.dispatchEvent(new window.Event("website-renderer-inline-style-stop"));
    assert.equal(target.hasAttribute("data-darkreader-inline-color"), false);
    target.style.setProperty(property, "site-authored", "important");
    effect.dispose();

    assert.equal(target.style.getPropertyValue(property), "site-authored");
    assert.equal(target.style.getPropertyPriority(property), "important");
    assert.equal(target.hasAttribute("data-darkreader-inline-color"), false);
});

test("bridge retirement preserves website writes during output suspension", (t) => {
    const {document, window} = page(t, "", "<p id='target'></p><p id='forged-target'></p>");
    const nativeSetProperty = window.CSSStyleDeclaration.prototype.setProperty;
    window.eval(inlineStyleBridge);
    const target = document.getElementById("target");
    const forgedTarget = document.getElementById("forged-target");
    const property = "--renderer-owned-inline-color";
    const websiteValue = "rgb(70, 80, 90)";
    let current = true;
    const effect = createAppliedEffect({
        document,
        renderer: {
            enable() {
                target.style.setProperty(property, "renderer-output", "important");
            },
            disable() {
                target.style.removeProperty(property);
                forgedTarget.style.removeProperty(property);
            },
            outputOwnership: {
                ownsStyleProperty: (element, name) =>
                    (element === target || element === forgedTarget) && name === property,
            },
        },
        isCurrent: () => current,
    });
    document.addEventListener("website-renderer-output-suspend", () => {
        target.style.setProperty(property, websiteValue, "important");
        nativeSetProperty.call(forgedTarget.style, property, "forged-value", "important");
        forgedTarget.dispatchEvent(new window.CustomEvent("website-renderer-inline-style-change", {
            bubbles: true,
            composed: true,
            detail: {
                action: "setProperty",
                propertyName: property,
                beforeStyle: "forged-before-style",
                afterStyle: forgedTarget.getAttribute("style"),
            },
        }));
    }, {once: true});

    current = false;
    document.dispatchEvent(new window.Event("website-renderer-inline-style-stop"));
    effect.dispose();

    assert.equal(target.style.getPropertyValue(property), websiteValue);
    assert.equal(target.style.getPropertyPriority(property), "important");
    assert.equal(forgedTarget.style.getPropertyValue(property), "");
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

test("website replace refreshes generated output through the stylesheet monitor", async (t) => {
    const {document, renderer, window} = page(t, "", "<p class='probe'>Example</p>");
    const prototype = window.CSSStyleSheet.prototype;
    const originalReplace = Object.getOwnPropertyDescriptor(prototype, "replace");
    const nativeInsertRule = prototype.insertRule;
    const nativeDeleteRule = prototype.deleteRule;
    Object.defineProperty(prototype, "replace", {
        configurable: true,
        writable: true,
        value(cssText) {
            const sheet = this;
            return Promise.resolve().then(() => {
                while (sheet.cssRules.length > 0) {
                    Reflect.apply(nativeDeleteRule, sheet, [0]);
                }
                Reflect.apply(nativeInsertRule, sheet, [cssText]);
                return sheet;
            });
        },
    });
    t.after(() => {
        if (originalReplace) {
            Object.defineProperty(prototype, "replace", originalReplace);
        } else {
            delete prototype.replace;
        }
    });

    const sheet = new window.CSSStyleSheet();
    sheet.insertRule(".probe { color: #123456; }");
    document.adoptedStyleSheets = [sheet];
    window.eval(inlineStyleBridge);
    const replacementNotifications = [];
    document.addEventListener("website-renderer-stylesheet-replaced", (event) => {
        replacementNotifications.push(event.detail);
    });
    const effect = createAppliedEffect({document, renderer, isCurrent: () => true});
    const monitor = new NativeAppearanceMonitor(document, {
        outputOwnership: renderer.outputOwnership,
        withOutputSuspended: (readWebsite) => effect.withOutputSuspended(readWebsite),
    });
    const abort = new window.AbortController();
    const stopObserving = monitor.observe((change) => {
        effect.refresh(change?.kind === "stylesheets" ? change.sheets : undefined);
    }, abort.signal);
    t.after(() => {
        abort.abort();
        stopObserving();
        effect.dispose();
    });
    const refreshStylesheets = renderer.refreshStylesheets;
    let refreshCount = 0;
    let refreshedSheets = [];
    const maximumRefreshes = 8;
    let refreshLoopDetected = false;
    renderer.refreshStylesheets = function (sheets) {
        refreshCount++;
        if (refreshCount > maximumRefreshes) {
            refreshLoopDetected = true;
            return false;
        }
        refreshedSheets.push(...sheets);
        return Reflect.apply(refreshStylesheets, this, [sheets]);
    };
    const generatedRules = () => [...(document.adoptedStyleSheets ?? [])]
        .filter((candidate) => candidate !== sheet)
        .flatMap((candidate) => [...(candidate.cssRules ?? [])])
        .filter((rule) => rule.cssText.includes(".probe"))
        .map((rule) => rule.cssText)
        .join("\n");
    const before = generatedRules();

    const replacedSheet = await sheet.replace(".probe { color: #fedcba; }");
    await frame(window);

    assert.equal(refreshLoopDetected, false, "renderer output mutations must not trigger a refresh loop");
    assert.equal(replacementNotifications.length, 1);
    assert.equal(replacementNotifications[0].address.root, "document");
    assert.equal(replacementNotifications[0].address.adoptedIndex, 0);
    assert.equal("sheet" in replacementNotifications[0], false);
    assert.ok(refreshCount > 0);
    assert.ok(refreshedSheets.includes(sheet));
    assert.equal(replacedSheet, sheet);
    assert.notEqual(generatedRules(), before);
    assert.match(generatedRules(), /var\(--darkreader-text-fedcba/);
    assert.doesNotMatch(generatedRules(), /var\(--darkreader-text-123456/);

    const beforeIncrementalRefresh = generatedRules();
    sheet.cssRules[0].style.setProperty("color", "#13579b");
    assert.equal(effect.refresh([sheet]), true);
    await frame(window);
    assert.notEqual(generatedRules(), beforeIncrementalRefresh);
    assert.match(generatedRules(), /var\(--darkreader-text-13579b/);
    assert.doesNotMatch(generatedRules(), /var\(--darkreader-text-fedcba/);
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

test("rendering preserves website form values and focus through suspension, disposal, and reactivation", (t) => {
    const {document, renderer} = page(
        t,
        "<style>input, textarea { color: rgb(20, 30, 40); }</style>",
        "<form><input id='name' value='initial'><textarea id='notes'>initial notes</textarea></form>",
    );
    const input = document.getElementById("name");
    const notes = document.getElementById("notes");
    const effect = createAppliedEffect({document, renderer, isCurrent: () => true});
    const generatedNodes = () => [...document.querySelectorAll("*")].filter((node) =>
        renderer.outputOwnership.isOwnedNode(node));
    assert.ok(generatedNodes().length > 0);
    input.value = "latest typed value";
    notes.value = "latest authored notes";
    input.focus();
    input.setSelectionRange(7, 12);

    const assertWebsiteFormState = () => {
        assert.equal(input.value, "latest typed value");
        assert.equal(notes.value, "latest authored notes");
        assert.equal(document.activeElement, input);
        assert.equal(input.selectionStart, 7);
        assert.equal(input.selectionEnd, 12);
    };
    assertWebsiteFormState();
    assert.equal(effect.withOutputSuspended(() => {
        assert.deepEqual(generatedNodes(), []);
        assertWebsiteFormState();
        return "website appearance read";
    }), "website appearance read");
    assertWebsiteFormState();
    assert.ok(generatedNodes().length > 0);

    effect.dispose();
    assertWebsiteFormState();
    assert.deepEqual(generatedNodes(), []);
    const reactivated = createAppliedEffect({document, renderer, isCurrent: () => true});
    assertWebsiteFormState();
    assert.ok(generatedNodes().length > 0);
    reactivated.dispose();
    assertWebsiteFormState();
    assert.deepEqual(generatedNodes(), []);
});

test("a reentrant suspension read waits until renderer output is removed", (t) => {
    const {document, renderer, window} = page(
        t,
        "<style>.probe { color: rgb(20, 30, 40); }</style>",
        "<p class='probe'>Example</p>",
    );
    const target = document.querySelector(".probe");
    const baselineColor = window.getComputedStyle(target).color;
    const effect = createAppliedEffect({document, renderer, isCurrent: () => true});
    const transformedColor = window.getComputedStyle(target).color;
    let nestedColor;
    let reentered = false;
    document.addEventListener("website-renderer-output-suspend", () => {
        if (reentered) {
            return;
        }
        reentered = true;
        effect.withOutputSuspended(() => {
            nestedColor = window.getComputedStyle(target).color;
        });
    });

    effect.withOutputSuspended(() => {});

    assert.notEqual(transformedColor, baselineColor);
    assert.equal(nestedColor, baselineColor);
    assert.equal(window.getComputedStyle(target).color, transformedColor);
    effect.dispose();
});

test("suspension filters renderer mutations and still forwards website mutations", async (t) => {
    const {document, renderer, window} = page(
        t,
        "<style>.probe { color: rgb(20, 30, 40); }</style>",
        "<p class='probe'>Example</p>",
    );
    const target = document.querySelector(".probe");
    const observed = [];
    const effect = createAppliedEffect({
        document,
        renderer,
        isCurrent: () => true,
        onMutation: (records) => observed.push(...records),
    });

    await frame(window);
    observed.length = 0;
    target.style.setProperty("outline-color", "rgb(80, 90, 100)");
    effect.withOutputSuspended(() => window.getComputedStyle(target).color);

    const pendingWebsiteMutationCount = observed.length;
    assert.ok(observed.some((record) => record.target === target));
    await frame(window);
    assert.equal(observed.length, pendingWebsiteMutationCount);
    target.style.setProperty("outline-color", "rgb(90, 100, 110)");
    await frame(window);

    assert.ok(observed.length > pendingWebsiteMutationCount);
    assert.ok(observed.some((record) => record.target === target));
    effect.dispose();
});

test("website writes to renderer-owned style properties remain observable", async (t) => {
    const {document, renderer, window} = page(
        t,
        "<style>.probe { color: rgb(20, 30, 40); }</style>",
        "<p class='probe' style='outline-color: rgb(80, 90, 100)'>Example</p>",
    );
    window.eval(inlineStyleBridge);
    const target = document.querySelector(".probe");
    const property = "--darkreader-inline-outline";
    const observed = [];
    const effect = createAppliedEffect({
        document,
        renderer,
        isCurrent: () => true,
        onMutation: (records) => observed.push(...records),
    });
    t.after(() => effect.dispose());
    await frame(window);
    assert.equal(renderer.outputOwnership.ownsStyleProperty(target, property), true);
    observed.length = 0;

    target.style.setProperty(property, "site-authored-value", "important");
    await frame(window);

    assert.ok(observed.some((record) => record.target === target && record.attributeName === "style"));
    effect.dispose();
    assert.equal(target.style.getPropertyValue(property), "site-authored-value");
    assert.equal(target.style.getPropertyPriority(property), "important");
});

test("forged inline-style notifications affect only owned state within the active effect", (t) => {
    const {document, window} = page(t, "", "<p id='target'></p>");
    const nativeSetProperty = Object.getOwnPropertyDescriptor(
        window.CSSStyleDeclaration.prototype,
        "setProperty",
    ).value;
    window.eval(inlineStyleBridge);
    const target = document.getElementById("target");
    const property = "--renderer-owned-probe";
    const unrelated = "color";
    target.style.setProperty(unrelated, "rgb(1, 2, 3)");
    let enableCount = 0;
    const renderer = {
        outputOwnership: {
            ownsStyleProperty: (element, name) => element === target && name === property,
            clear() {},
        },
        enable() {
            enableCount++;
            target.style.setProperty(property, "renderer-generated");
        },
        disable() {
            target.style.removeProperty(property);
        },
    };
    const effect = createAppliedEffect({document, renderer, isCurrent: () => true});

    const styleText = target.getAttribute("style");
    target.dispatchEvent(new window.CustomEvent("website-renderer-inline-style-change", {
        bubbles: true,
        composed: true,
        detail: {
            action: "setProperty",
            propertyName: property,
            beforeStyle: null,
            afterStyle: "stale",
            value: "forged-value",
        },
    }));
    for (const propertyName of [property, unrelated]) {
        target.dispatchEvent(new window.CustomEvent("website-renderer-inline-style-change", {
            bubbles: true,
            composed: true,
            detail: {
                action: "setProperty",
                propertyName,
                beforeStyle: styleText,
                afterStyle: styleText,
                value: "forged-value",
                priority: "important",
            },
        }));
    }
    target.style.setProperty(unrelated, "rgb(10, 20, 30)");
    effect.dispose();

    // A forged no-op hint may preserve the existing owned declaration in v1.
    assert.equal(target.style.getPropertyValue(property), "renderer-generated");
    assert.equal(target.style.getPropertyPriority(property), "");
    assert.equal(target.style.getPropertyValue(unrelated), "rgb(10, 20, 30)");
    assert.equal(Object.getOwnPropertyDescriptor(
        window.CSSStyleDeclaration.prototype,
        "setProperty",
    ).value, nativeSetProperty);
    assert.equal(effect.refresh(), false);
    assert.equal(effect.withOutputSuspended(() => null), false);
    assert.equal(enableCount, 1);

    const retiredStyleText = target.getAttribute("style");
    target.dispatchEvent(new window.CustomEvent("website-renderer-inline-style-change", {
        bubbles: true,
        composed: true,
        detail: {
            action: "setProperty",
            propertyName: property,
            beforeStyle: retiredStyleText,
            afterStyle: retiredStyleText,
        },
    }));
    assert.equal(enableCount, 1);
    assert.equal(target.getAttribute("style"), retiredStyleText);
});

test("website inline writes during renderer hooks remain restorable", (t) => {
    const {document, window} = page(t, "", "<p id='target'></p>");
    window.eval(inlineStyleBridge);
    const target = document.getElementById("target");
    const property = "--renderer-owned-hook-probe";
    const renderer = {
        outputOwnership: {
            ownsStyleProperty: (element, name) => element === target && name === property,
            clear() {},
        },
        enable() {
            target.style.setProperty(property, "renderer-output");
        },
        disable() {
            target.style.removeProperty(property);
        },
    };
    let writeCount = 0;
    document.addEventListener("website-renderer-output-write-stop", () => {
        if (writeCount === 0) {
            writeCount++;
            target.style.setProperty(property, "site-authored", "important");
        }
    });

    const effect = createAppliedEffect({document, renderer, isCurrent: () => true});
    effect.dispose();

    assert.equal(writeCount, 1);
    assert.equal(target.style.getPropertyValue(property), "site-authored");
    assert.equal(target.style.getPropertyPriority(property), "important");
});

test("toggleAttribute removal becomes the latest authored inline state", (t) => {
    const {document, window} = page(t, "", "<p id='target'></p>");
    window.eval(inlineStyleBridge);
    const target = document.getElementById("target");
    target.style.setProperty("color", "rgb(1, 2, 3)", "important");
    const lease = globalThis.WebsiteRenderer.createInlineStyleLease({
        document,
        isCurrent: () => true,
        outputOwnership: {ownsStyleProperty: (element, name) => element === target && name === "color"},
    });

    target.style.setProperty("color", "rgb(40, 50, 60)", "important");
    target.toggleAttribute("style");
    document.dispatchEvent(new window.Event("website-renderer-output-write-start"));
    target.style.setProperty("color", "rgb(70, 80, 90)");
    document.dispatchEvent(new window.Event("website-renderer-output-write-stop"));
    lease.restoreLatest();

    assert.equal(target.style.getPropertyValue("color"), "");
    assert.equal(target.hasAttribute("style"), false);
    lease.dispose();
});

test("suspension forwards website mutations made during renderer writes", async (t) => {
    const {document, renderer, window} = page(
        t,
        "<style>.probe { color: rgb(20, 30, 40); }</style>",
        "<p class='probe'>Example</p>",
    );
    const target = document.querySelector(".probe");
    const observed = [];
    const effect = createAppliedEffect({
        document,
        renderer,
        isCurrent: () => true,
        onMutation: (records) => observed.push(...records),
    });
    await frame(window);
    observed.length = 0;

    let websiteWriteCount = 0;
    document.addEventListener("website-renderer-output-write-stop", () => {
        if (websiteWriteCount === 0) {
            websiteWriteCount++;
            target.style.setProperty("outline-color", "rgb(80, 90, 100)");
        }
    }, {once: true});

    effect.withOutputSuspended(() => window.getComputedStyle(target).color);
    await frame(window);

    assert.equal(websiteWriteCount, 1);
    assert.ok(observed.some((record) => record.target === target && record.attributeName === "style"));
    const observedCount = observed.length;
    await frame(window);
    assert.equal(observed.length, observedCount);
    effect.dispose();
});

test("suspension resumes output after renderer disable throws", async (t) => {
    const {document, renderer, window} = page(
        t,
        "<style>.probe { color: rgb(20, 30, 40); }</style>",
        "<p class='probe'>Example</p>",
    );
    const target = document.querySelector(".probe");
    const baselineColor = window.getComputedStyle(target).color;
    const disableError = new Error("disable failed after removing renderer output");
    const observed = [];
    const disable = renderer.disable;
    let throwOnDisable = false;
    renderer.disable = () => {
        disable.call(renderer);
        if (throwOnDisable) {
            throwOnDisable = false;
            throw disableError;
        }
    };
    const effect = createAppliedEffect({
        document,
        renderer,
        isCurrent: () => true,
        onMutation: (records) => observed.push(...records),
    });
    await frame(window);
    const transformedColor = window.getComputedStyle(target).color;

    let websiteWriteCount = 0;
    document.addEventListener("website-renderer-output-write-stop", () => {
        if (websiteWriteCount === 0) {
            websiteWriteCount++;
            target.style.setProperty("outline-color", "rgb(80, 90, 100)");
        }
    }, {once: true});
    throwOnDisable = true;

    assert.throws(
        () => effect.withOutputSuspended(() => window.getComputedStyle(target).color),
        (error) => error === disableError,
    );

    assert.equal(websiteWriteCount, 1);
    assert.notEqual(transformedColor, baselineColor);
    assert.equal(window.getComputedStyle(target).color, transformedColor);
    await frame(window);
    assert.ok(observed.some((record) => record.target === target && record.attributeName === "style"));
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
    renderer.Plugins = {
        authorize: async () => true,
        fetch: ({url}) => window.fetch(url),
    };
    const body = window.document.body;
    body.style.backgroundImage = 'url("/pending.png")';
    renderer.enable();
    assert.equal(await requested, "http://localhost/pending.png");
    return {body, failRequest};
}

test("an in-flight image read stays with its original renderer hooks", {timeout: 3000}, async (t) => {
    const {document, renderer, window} = page(t);
    document.body.style.backgroundImage = 'url("/retired.png")';
    let authorizationCalls = 0;
    let retired = false;
    let originalFetchCalls = 0;
    let replacementAuthorizationCalls = 0;
    let replacementFetchCalls = 0;
    const replacementPlugins = {
        authorize: async () => {
            replacementAuthorizationCalls++;
            return true;
        },
        fetch: async () => {
            replacementFetchCalls++;
            return "p { color: blue; }";
        },
    };
    renderer.Plugins = {
        authorize: () => {
            authorizationCalls++;
            if (authorizationCalls !== 2) return true;
            return new Promise((resolve) => {
                resolve(true);
                window.queueMicrotask(() => {
                    retired = true;
                    renderer.disable();
                    document.body.style.backgroundImage = "none";
                    renderer.Plugins = replacementPlugins;
                    renderer.enable();
                });
            });
        },
        fetch: async () => {
            originalFetchCalls++;
            return "p { color: green; }";
        },
    };

    renderer.enable();
    for (let attempt = 0; attempt < 8 && !retired; attempt++) await frame(window);
    assert.equal(retired, true);
    for (let attempt = 0; attempt < 4; attempt++) await frame(window);

    assert.deepEqual(
        {authorizationCalls, originalFetchCalls, replacementAuthorizationCalls, replacementFetchCalls},
        {authorizationCalls: 2, originalFetchCalls: 0, replacementAuthorizationCalls: 0, replacementFetchCalls: 0},
    );
    assert.equal(replacementAuthorizationCalls, 0);
    assert.equal(replacementFetchCalls, 0);
    renderer.disable();
});

test("a late response cannot ask replacement renderer hooks for authority", {timeout: 3000}, async (t) => {
    const {document, renderer, window} = page(t);
    document.body.style.backgroundImage = 'url("/retired.png")';
    let authorizationCalls = 0;
    let originalFetchCalls = 0;
    let replacementAuthorizationCalls = 0;
    let replacementFetchCalls = 0;
    let resolveOriginalFetch;
    const replacementPlugins = {
        authorize: async () => {
            replacementAuthorizationCalls++;
            return true;
        },
        fetch: async () => {
            replacementFetchCalls++;
            return "p { color: blue; }";
        },
    };
    renderer.Plugins = {
        authorize: async () => {
            authorizationCalls++;
            return true;
        },
        fetch: () => {
            originalFetchCalls++;
            return new Promise((resolve) => {
                resolveOriginalFetch = resolve;
            });
        },
    };

    renderer.enable();
    for (let attempt = 0; attempt < 8 && originalFetchCalls === 0; attempt++) await frame(window);
    assert.equal(originalFetchCalls, 1);

    renderer.disable();
    document.body.style.backgroundImage = "none";
    renderer.Plugins = replacementPlugins;
    renderer.enable();
    resolveOriginalFetch("p { color: green; }");
    for (let attempt = 0; attempt < 4; attempt++) await frame(window);

    assert.deepEqual(
        {authorizationCalls, originalFetchCalls, replacementAuthorizationCalls, replacementFetchCalls},
        {authorizationCalls: 2, originalFetchCalls: 1, replacementAuthorizationCalls: 0, replacementFetchCalls: 0},
    );
    renderer.disable();
});

const pendingImageDataURL = "data:image/png;base64,AA==";

function holdSameURLImageRequests(renderer, window) {
    const requests = [];
    window.createImageBitmap = async () => ({width: 1, height: 1, close() {}});
    window.HTMLCanvasElement.prototype.getContext = () => ({
        imageSmoothingEnabled: false,
        clearRect() {},
        drawImage() {},
        getImageData: () => ({data: new Uint8ClampedArray([255, 255, 255, 255])}),
    });
    window.URL.createObjectURL = () => "blob:http://localhost/image";
    window.fetch = (url) => new Promise((resolve, reject) => {
        const request = {
            url,
            settled: false,
            resolve(value) {
                request.settled = true;
                resolve(value);
            },
            reject(reason) {
                request.settled = true;
                reject(reason);
            },
        };
        requests.push(request);
    });
    renderer.Plugins = {
        authorize: async () => true,
        fetch: ({url}) => window.fetch(url),
    };
    const body = window.document.body;
    body.style.backgroundImage = "url('/pending.png')";
    return {body, requests};
}

async function waitForImageRequests(window, requests, count) {
    for (let attempt = 0; attempt < 8 && requests.length < count; attempt++) {
        await frame(window);
    }
    assert.equal(requests.length, count);
}

async function exerciseOldImageCompletion(t, settleOld, settleCurrent, expectedCurrentValue) {
    const {renderer, window} = page(t);
    const {body, requests} = holdSameURLImageRequests(renderer, window);
    renderer.enable();
    await waitForImageRequests(window, requests, 1);

    renderer.disable();
    renderer.enable();
    await waitForImageRequests(window, requests, 2);

    settleOld(requests[0]);
    await frame(window);
    await frame(window);
    assert.equal(requests[1].settled, false, "the retired owner cannot settle the active request");

    settleCurrent(requests[1]);
    for (let attempt = 0; attempt < 6; attempt++) await frame(window);

    assert.equal(requests.length, 2, "the active image owner should settle its own waiters without another transport");
    const actualCurrentValue = body.style.getPropertyValue("--darkreader-inline-bgimage");
    assert.equal(actualCurrentValue !== "", expectedCurrentValue);
    renderer.disable();
}

test("late image fulfillment cannot settle waiters owned by a reactivated renderer", {timeout: 3000}, async (t) => {
    await exerciseOldImageCompletion(
        t,
        (request) => request.resolve(pendingImageDataURL),
        (request) => request.reject(new Error("The active read should remain independent")),
        false,
    );
});

test("late image rejection cannot settle waiters owned by a reactivated renderer", {timeout: 3000}, async (t) => {
    await exerciseOldImageCompletion(
        t,
        (request) => request.reject(new Error("Retired image read failed")),
        (request) => request.resolve(pendingImageDataURL),
        true,
    );
});

test("renderer cleanup continues after a registered cleaner throws", {timeout: 3000}, (t) => {
    const {renderer, window} = page(t);
    renderer.enable();
    const originalRemoveEventListener = window.EventTarget.prototype.removeEventListener;
    const cleanupFailure = new Error("renderer cleaner failed");
    let shouldFail = true;
    let removals = 0;
    window.EventTarget.prototype.removeEventListener = function (...args) {
        removals++;
        if (shouldFail) {
            shouldFail = false;
            throw cleanupFailure;
        }
        return originalRemoveEventListener.apply(this, args);
    };
    try {
        assert.throws(() => renderer.disable(), (error) => error === cleanupFailure);
    } finally {
        window.EventTarget.prototype.removeEventListener = originalRemoveEventListener;
    }

    assert.ok(removals > 1, "later registered cleanups still run after the first failure");
});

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

    assert.equal(body.style.getPropertyValue("--darkreader-inline-bgimage"), "");
    assert.equal(body.style.backgroundImage, 'url("/pending.png")');
    renderer.disable();
    assert.equal(body.style.getPropertyValue("--darkreader-inline-bgimage"), "");
});
