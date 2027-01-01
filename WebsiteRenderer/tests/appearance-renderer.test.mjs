import assert from "node:assert/strict";
import test from "node:test";
import {JSDOM} from "jsdom";
import {loadRuntime} from "./runtime-helpers.mjs";

const appearance = {
    mode: "palette",
    theme: "ocean",
    background: "#102030",
    text: "#e0f4ff",
    link: "#62d2ed",
    brightness: 200,
    contrast: 0,
    saturation: 180,
    warmth: 60,
    imageDimming: 75,
};

test("maps explicit appearance roles and ordered transforms into maintained renderer fixes", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());

    const runtime = loadRuntime(window);
    assert.equal(typeof runtime.createAppearanceConfiguration, "function");
    if (typeof runtime.createAppearanceConfiguration !== "function") return;

    const configuration = runtime.createAppearanceConfiguration(appearance, {
        version: "fixture-v1",
        css: ".compatibility-banner { color: #ffffff !important; }",
    });

    assert.equal(configuration.strategy, "palette");
    assert.equal(configuration.theme.mode, 1);
    assert.equal(configuration.theme.brightness, 200);
    assert.equal(configuration.theme.contrast, 0);
    assert.equal(configuration.theme.saturation, 180);
    assert.equal(configuration.theme.sepia, 60);
    assert.equal(configuration.theme.darkSchemeBackgroundColor, "#102030");
    assert.equal(configuration.theme.darkSchemeTextColor, "#e0f4ff");
    assert.match(configuration.fixes.css, /#62d2ed/);
    assert.match(configuration.fixes.css, /brightness\(2\) contrast\(0\) saturate\(1\.8\) sepia\(0\.6\)/);
    assert.match(configuration.fixes.css, /compatibility-banner/);
    assert.deepEqual(configuration.fixes.ignoreInlineStyle, ["*"]);
    assert.equal(configuration.compatibilityVersion, "fixture-v1");
    assert.doesNotMatch(configuration.fixes.css, /sepia\(60%\)/);
});

test("keeps the inline override policy on first enable, suspension re-enable, and appearance reconfiguration", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());

    const runtime = loadRuntime(window);
    const enabledFixes = [];
    const renderer = {
        enable(_theme, fixes) { enabledFixes.push(fixes); },
        disable() {},
        refreshStylesheets() {},
        outputOwnership: {},
    };
    const effect = runtime.createAppearanceEffect({
        document: window.document,
        renderer,
        appearance,
        isCurrent: () => true,
    });
    t.after(() => effect.dispose());

    assert.equal(enabledFixes.length, 1);
    assert.deepEqual(enabledFixes[0].ignoreInlineStyle, ["*"]);
    assert.equal(effect.withOutputSuspended(() => "site snapshot"), "site snapshot");
    assert.equal(enabledFixes.length, 2);
    assert.deepEqual(enabledFixes[1].ignoreInlineStyle, ["*"]);

    effect.dispose();
    const editedEffect = runtime.createAppearanceEffect({
        document: window.document,
        renderer,
        appearance: {...appearance, warmth: 70},
        isCurrent: () => true,
    });
    t.after(() => editedEffect.dispose());
    assert.equal(enabledFixes.length, 3);
    assert.deepEqual(enabledFixes[2].ignoreInlineStyle, ["*"]);
    editedEffect.dispose();
});

test("accepts CSS color syntax supported by the page renderer", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());

    const originalCSS = Object.getOwnPropertyDescriptor(globalThis, "CSS");
    Object.defineProperty(globalThis, "CSS", {
        configurable: true,
        value: {
            supports: (property, value) => property === "color" &&
                ["purple", "papayawhip", "papayawhip/**/", "currentColor", "var(--accent)", "inherit"].includes(value),
        },
    });
    t.after(() => {
        if (originalCSS) Object.defineProperty(globalThis, "CSS", originalCSS);
        else delete globalThis.CSS;
    });
    const runtime = loadRuntime(window);
    const configuration = runtime.createAppearanceConfiguration({
        ...appearance,
        background: "papayawhip",
        link: "purple",
    });

    assert.equal(configuration.theme.darkSchemeBackgroundColor, "papayawhip");
    assert.match(configuration.fixes.css, /color: purple/);
    for (const value of ["currentColor", "var(--accent)", "inherit"]) {
        assert.throws(
            () => runtime.createAppearanceConfiguration({...appearance, background: value}),
            /background color is invalid/,
        );
    }
    assert.throws(
        () => runtime.createAppearanceConfiguration({...appearance, background: "papayawhip/**/"}),
        /background color is invalid/,
    );
});

test("rejects adjustment values outside the resolver's render-supported ranges", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());

    const runtime = loadRuntime(window);
    for (const [field, value] of [
        ["brightness", 201],
        ["contrast", -1],
        ["saturation", 201],
        ["warmth", 101],
        ["imageDimming", 101],
    ]) {
        assert.throws(
            () => runtime.createAppearanceConfiguration({...appearance, [field]: value}),
            new RegExp(`${field}.*range`, "i"),
        );
    }
});

test("dims content images while preserving charts, decorative media, and controls", (t) => {
    const window = new JSDOM(`<!doctype html><html><head></head><body>
        <img id="content" alt="A coastal map">
        <img id="decorative" alt="">
        <img id="hidden" alt="A hidden map" aria-hidden="true">
        <nav><img id="navigation" alt="Menu"></nav>
        <button><img id="control" alt="Search"></button>
        <a href="/partner" aria-label="Visit partner"><img id="linked-icon" alt="" aria-hidden="true"></a>
        <a href="/story"><img id="linked-content" alt="A lighthouse beside the shore"></a>
        <a href="/community" aria-label="Visit community"><span id="linked-semantic-content" role="img" aria-label="Community mural"></span></a>
        <div id="background" style="background-image: url(data:image/png;base64,AA==)"></div>
        <div id="named-background" role="img" aria-label="A mountain range"></div>
        <video id="video" poster="data:image/png;base64,AA=="></video>
        <svg id="vector-chart" role="img" aria-label="A two-series chart"><rect width="20" height="20" fill="#62d2ed"></rect></svg>
        <div id="vector-chart-wrapper" role="img" aria-label="A wrapped chart"><svg><rect width="20" height="20" fill="#62d2ed"></rect></svg></div>
        <canvas id="chart" role="img" aria-label="A labeled chart"></canvas>
        <div id="chart-wrapper" role="img" aria-label="A chart wrapper"><canvas></canvas></div>
    </body></html>`, {pretendToBeVisual: true}).window;
    t.after(() => window.close());

    const runtime = loadRuntime(window);
    const configuration = runtime.createAppearanceConfiguration({...appearance, imageDimming: 75});
    const style = window.document.createElement("style");
    style.textContent = configuration.fixes.css;
    window.document.head.append(style);

    const computedFilter = (id) => window.getComputedStyle(window.document.getElementById(id)).filter;
    assert.equal(computedFilter("content"), "brightness(0.25)");
    assert.equal(computedFilter("decorative"), "none");
    assert.equal(computedFilter("hidden"), "none");
    assert.equal(computedFilter("navigation"), "none");
    assert.equal(computedFilter("control"), "none");
    assert.equal(computedFilter("linked-icon"), "none");
    assert.equal(computedFilter("linked-content"), "brightness(0.25)");
    assert.equal(computedFilter("linked-semantic-content"), "brightness(0.25)");
    assert.equal(computedFilter("background"), "none");
    assert.equal(computedFilter("named-background"), "brightness(0.25)");
    assert.equal(computedFilter("video"), "none");
    assert.equal(computedFilter("vector-chart"), "none");
    assert.equal(computedFilter("vector-chart-wrapper"), "none");
    assert.equal(computedFilter("chart"), "none");
    assert.equal(computedFilter("chart-wrapper"), "none");
});

test("adaptive and palette modes both preserve explicit background and text roles", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());

    const runtime = loadRuntime(window);
    const adaptive = runtime.createAppearanceConfiguration({...appearance, mode: "adaptive"});
    const palette = runtime.createAppearanceConfiguration(appearance);
    assert.equal(adaptive.strategy, "adaptive");
    assert.equal(adaptive.theme.mode, 1);
    assert.equal(adaptive.theme.darkSchemeBackgroundColor, appearance.background);
    assert.equal(adaptive.theme.darkSchemeTextColor, appearance.text);
    assert.equal(palette.theme.darkSchemeBackgroundColor, appearance.background);
    assert.equal(palette.theme.darkSchemeTextColor, appearance.text);
});

test("keeps form-control borders tied to the rendered text color after a background edit", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());

    const runtime = loadRuntime(window);
    const configuration = runtime.createAppearanceConfiguration({
        ...appearance,
        mode: "adaptive",
        background: "#453258",
        text: "#e8eaed",
    });

    assert.match(configuration.fixes.css, /input:not\(\[type=['\"]image['\"]\]\)/);
    assert.match(configuration.fixes.css, /border-color: currentColor !important;/);
});

test("does not resume an inactive renderer when authority changes during setup", (t) => {
    const window = new JSDOM("<!doctype html><html><head></head><body></body></html>", {
        pretendToBeVisual: true,
        runScripts: "outside-only",
    }).window;
    t.after(() => window.close());

    const runtime = loadRuntime(window);
    assert.equal(typeof runtime.createAppearanceEffect, "function");
    if (typeof runtime.createAppearanceEffect !== "function") return;

    const renderer = {
        enable() { assert.fail("an inactive effect must not enable renderer defaults"); },
        disable() {},
        refreshStylesheets() {},
        outputOwnership: {},
    };
    for (const [checks, expectedLookups] of [[[false, true], 0], [[true, true, false, true], 1]]) {
        let checkCount = 0;
        let fixLookups = 0;
        const effect = runtime.createAppearanceEffect({
            document: window.document,
            renderer,
            appearance,
            url: "https://compatibility.example/article",
            isCurrent: () => checks[Math.min(checkCount++, checks.length - 1)],
            compatibilityFixesForURL: () => {
                fixLookups += 1;
                return {version: "fixture-v1", css: ".compatibility-banner { color: white; }"};
            },
        });
        assert.equal(fixLookups, expectedLookups);
        assert.equal(effect.refresh(), false);
        assert.equal(effect.invalidateResource("https://compatibility.example/image"), false);
        effect.dispose();
    }
});
