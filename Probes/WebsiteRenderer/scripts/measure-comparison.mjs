/* global getComputedStyle, requestAnimationFrame, performance, navigator, innerWidth, innerHeight, devicePixelRatio, matchMedia, location, fetch */
import {createHash} from "node:crypto";
import {mkdir, readFile, writeFile} from "node:fs/promises";
import path from "node:path";
import {pathToFileURL} from "node:url";

const [dependencies, detectorPath, rendererPath, outputPath] = process.argv.slice(2);
if (!dependencies || !detectorPath || !rendererPath || !outputPath) {
    throw new Error("Supply tool modules, detector bundle, renderer bundle and output directory.");
}
const {webkit} = await import(pathToFileURL(path.join(dependencies, "playwright/index.mjs")).href);
const {PNG} = await import(pathToFileURL(path.join(dependencies, "pngjs/lib/png.js")).href)
    .then(({default: png}) => png);
const renderer = await readFile(rendererPath, "utf8");
const detector = await readFile(detectorPath, "utf8");
const sha = (bytes) => createHash("sha256").update(bytes).digest("hex");
const base = "http://localhost:4174/fixture.html?comparison=1";
const result = {renderer: sha(renderer), detector: sha(detector), appearance: {}, native: {}};
const fixtureFiles = [base, "/comparison.js", "/comparison.css", "/comparison-alternate.css", "/comparison-native.css",
    "/comparison-photo.jpg", "/comparison-screenshot.png", "/comparison-art.svg", "/comparison-video.mp4"];
result.fixture = Object.fromEntries(await Promise.all(fixtureFiles.map(async (entry) => {
    const url = new URL(entry, base);
    const response = await globalThis.fetch(url);
    if (!response.ok) throw new Error(`Fixture request failed with ${response.status} for ${url.pathname}`);
    return [url.pathname, sha(Buffer.from(await response.arrayBuffer()))];
})));
await mkdir(outputPath, {recursive: true});
const browser = await webkit.launch();
const viewport = {width: 1024, height: 768};
const colorNames = [
    "hero", "article", "article-heading", "body-copy", "article-link", "muted", "success", "error",
    "note", "station", "selected", "submit", "charts", "series-a", "series-b", "series-canvas", "sprite", "photo",
    "screenshot", "art", "photo-background", "video", "inserted", "linked", "variable", "inline", "cssom",
];
async function read(page) {
    return page.evaluate((names) => {
        const props = ["backgroundColor", "color", "borderTopColor", "outlineColor", "outlineStyle",
            "outlineWidth", "textDecorationLine", "filter", "backgroundImage", "stroke", "fill", "opacity"];
        function style(element) {
            if (!element) return null;
            const computed = getComputedStyle(element);
            return Object.fromEntries(props.map((name) => [name, computed[name]]));
        }
        const root = document.documentElement;
        const shadow = document.getElementById("shadow").shadowRoot;
        return {
            root: style(root), mode: root.dataset.darkreaderMode ?? null,
            nodes: Object.fromEntries(names.map((id) => [id, style(document.getElementById(id))])),
            shadow: {open: style(shadow.querySelector("#open")), adopted: style(shadow.querySelector("#adopted")),
                authoredRules: shadow.getElementById("site-shadow-style").textContent,
                sheetCount: shadow.adoptedStyleSheets?.length, closedInaccessible: !document.getElementById("closed-shadow").shadowRoot},
            themeColor: document.querySelector('meta[name="theme-color"]').content,
            sequence: document.getElementById("sequence").value,
            note: document.getElementById("note").value, focus: document.activeElement?.id,
            focusInViewport: (() => {
                const rect = document.activeElement?.getBoundingClientRect();
                return Boolean(rect && rect.width && rect.height && rect.top < innerHeight && rect.bottom > 0 &&
                    rect.left < innerWidth && rect.right > 0);
            })(),
            selected: document.getElementById("selected").checked, station: document.getElementById("station").value,
            disabled: Boolean(document.querySelector("#form button:disabled")),
            saved: document.getElementById("saved").value, video: document.getElementById("video").dataset.frame,
            paint: performance.getEntriesByType("paint").map(({name, startTime}) => ({name, startTime})),
        };
    }, colorNames);
}
async function load(context, suffix = "") {
    const page = await context.newPage();
    await page.goto(base + suffix, {waitUntil: "load"});
    await page.waitForFunction(() => document.documentElement.dataset.fixtureReady === "true");
    await page.waitForFunction(() => Math.abs(Number(document.getElementById("video").dataset.frame) - 0.5) < 0.01,
        undefined, {timeout: 4000});
    return page;
}
async function activate(page, options = {}) {
    await page.evaluate(renderer);
    await page.evaluate((theme) => globalThis.DarkReader.enable(theme), options);
    await page.waitForFunction(() => document.documentElement.dataset.darkreaderMode === "dynamic");
    await settle(page);
}
function settle(page) {
    return page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
}
async function images(page) {
    const outputs = {};
    for (const id of ["photo", "screenshot", "art", "photo-background", "video"]) {
        const box = page.locator("#" + id);
        const shot = await box.screenshot();
        const decoded = PNG.sync.read(shot);
        const {width, height, data} = decoded;
        const pixels = [];
        for (let y = 3; y < height - 3; y++) {
            pixels.push(data.subarray((y * width + 3) * 4, ((y + 1) * width - 3) * 4));
        }
        const rgb = (x, y) => Array.from(data.subarray((y * width + x) * 4, (y * width + x) * 4 + 3));
        outputs[id] = {rgba: sha(Buffer.concat(pixels)), width, height,
            rgb: [rgb(Math.floor(width / 2), Math.floor(height / 2)), rgb(10, 10)]};
    }
    outputs.canvasBitmap = await page.locator("#series-canvas").evaluate((element) => element.toDataURL());
    outputs.canvasBitmap = sha(outputs.canvasBitmap);
    return outputs;
}
async function action(page, step) {
    const start = Date.now();
    await page.locator("#site-action").click();
    await page.waitForFunction((value) => document.getElementById("sequence").value === value, step + ": loaded");
    await settle(page);
    return Date.now() - start;
}
async function detect(page) {
    return page.evaluate(() => new Promise((resolve) => {
        globalThis.AuditDetector.runDarkThemeDetector(resolve, []);
        globalThis.setTimeout(() => resolve(null), 1200);
    }));
}
try {
    const context = await browser.newContext({viewport, deviceScaleFactor: 1, colorScheme: "light", locale: "en-US"});
    const off = await load(context);
    result.environment = await off.evaluate(() => ({ua: navigator.userAgent, width: innerWidth, height: innerHeight,
        ratio: devicePixelRatio, colorScheme: matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light",
        locale: navigator.language}));
    await off.keyboard.press("Tab");
    result.appearance.off = await read(off);
    result.mediaOff = await images(off);
    await off.screenshot({path: path.join(outputPath, "article-off.png"), fullPage: true});
    await off.close();

    for (const [name, options] of Object.entries({
        adaptive: {},
        palette: {darkSchemeBackgroundColor: "#172b3d", darkSchemeTextColor: "#f7ebd4"},
        background: {darkSchemeBackgroundColor: "#172b3d"},
        text: {darkSchemeTextColor: "#f7ebd4"},
        linkProbe: {linkColor: "#ff0055"},
        brightness: {brightness: 78}, contrast: {contrast: 82}, gray: {grayscale: 55},
        sepia: {sepia: 45}, saturationProbe: {saturation: 40}, warmthProbe: {warmth: 40},
        dimmingProbe: {imageDimming: 45},
    })) {
        const page = await load(context);
        await activate(page, options);
        await page.keyboard.press("Tab");
        result.appearance[name] = await read(page);
        if (name === "adaptive" || name === "dimmingProbe") result[name + "Media"] = await images(page);
        if (name === "adaptive") {
            await page.screenshot({path: path.join(outputPath, "article-adaptive.png"), fullPage: true});
        }
        await page.close();
    }

    for (const name of ["off", "candidate"]) {
        const page = await load(context);
        if (name === "candidate") await activate(page);
        await page.locator("#station").selectOption("East");
        await page.locator("#note").fill("synthetic note");
        await page.locator("#note").press("Enter");
        await page.locator("#note").focus();
        const before = await read(page);
        const completionMs = await action(page, 1);
        const focusAfterSiteAction = await page.evaluate(() => document.activeElement?.id);
        await page.locator("#note").focus();
        const active = await read(page);
        await page.evaluate(() => new Promise((resolve) => globalThis.setTimeout(resolve, 500)));
        const later = await read(page);
        if (name === "candidate") await page.evaluate(() => globalThis.DarkReader.disable());
        await settle(page);
        result[name + "Dynamic"] = {before, active, later, after: await read(page), focusAfterSiteAction, completionMs, url: page.url()};
        await page.close();
    }

    const marker = await load(context);
    await marker.evaluate(detector);
    const markerBaseline = await detect(marker);
    await marker.evaluate(() => {
        const style = document.createElement("style");
        style.id = "authored-detector-marker";
        style.className = "darkreader";
        style.textContent = ":root, article, section { background: #181d28 !important; color: #f0edf6 !important; }";
        document.head.append(style);
    });
    const markerDark = (await read(marker)).root.backgroundColor;
    const markerDecision = await detect(marker);
    await marker.evaluate(() => { document.getElementById("authored-detector-marker").sheet.disabled = true; });
    const disabledMarkerBefore = (await read(marker)).root.backgroundColor;
    await detect(marker);
    const disabledMarkerAfter = await marker.evaluate(() => ({background: getComputedStyle(document.documentElement).backgroundColor,
        disabled: document.getElementById("authored-detector-marker").sheet.disabled}));
    result.native.siteMarker = {markerBaseline, markerDark, markerDecision, disabledMarkerBefore, disabledMarkerAfter};
    await marker.close();

    result.native.explicitThemeControl = {};
    for (const effectiveActivation of ["Off", "On"]) {
        const page = await load(context, "&native=dark");
        await page.evaluate(detector);
        const detected = await detect(page);
        const sample = () => page.locator("#article").evaluate((article) => ({
            color: getComputedStyle(article).backgroundColor,
            mode: document.documentElement.dataset.darkreaderMode ?? null,
        }));
        const before = await sample();
        if (effectiveActivation === "On") {
            await activate(page, {darkSchemeBackgroundColor: "#172b3d", darkSchemeTextColor: "#f7ebd4"});
        }
        const afterChoice = await sample();
        if (effectiveActivation === "On") await page.evaluate(() => globalThis.DarkReader.disable());
        await settle(page);
        result.native.explicitThemeControl[effectiveActivation] = {detected, before, afterChoice, afterDisable: await sample()};
        await page.close();
    }

    const pending = await load(context, "&delay=1");
    await activate(pending);
    let releaseSheet;
    const heldSheet = new Promise((resolve) => { releaseSheet = resolve; });
    await pending.route("**/comparison-alternate.css?step=1&delay=1", async (route) => {
        await heldSheet;
        await route.continue();
    });
    await pending.locator("#note").fill("pending sheet");
    await pending.locator("#site-action").click();
    await pending.locator("#note").focus();
    const beforeDisable = await read(pending);
    await pending.evaluate(() => globalThis.DarkReader.disable());
    const beforeRelease = await read(pending);
    releaseSheet();
    await pending.waitForFunction(() => document.getElementById("sequence").value === "1: loaded");
    await settle(pending);
    result.delayed = {beforeDisable, beforeRelease, after: await read(pending)};
    await pending.close();

    for (const [name, suffix, opts] of [
        ["lightHero", "", null], ["initialDark", "&native=dark", null],
        ["adaptiveOutput", "", {}], ["customOutput", "", {darkSchemeBackgroundColor: "#172b3d", darkSchemeTextColor: "#f7ebd4"}],
    ]) {
        const page = await load(context, suffix);
        if (opts) await activate(page, opts);
        await page.evaluate(detector);
        const calls = [];
        for (let i = 0; i < 3; i++) calls.push(await detect(page));
        await page.locator("#site-theme").click();
        await settle(page);
        calls.push(await detect(page));
        const firstTransition = await read(page);
        await page.locator("#site-theme").click();
        await settle(page);
        calls.push(await detect(page));
        const lastTransition = await read(page);
        result.native[name] = {calls, colors: [firstTransition.root.backgroundColor, lastTransition.root.backgroundColor],
            rendererActive: lastTransition.mode};
        await page.close();
    }

    const frames = await context.newPage();
    const requests = [];
    const responseEvidence = [];
    frames.on("response", (response) => {
        requests.push([response.url(), response.status()]);
        responseEvidence.push((async () => ({url: response.url(), status: response.status(),
            sha256: await response.body().then(sha, () => null)}))());
    });
    await frames.goto("http://localhost:4174/fixture.html?comparison=frames", {waitUntil: "load"});
    const capture = () => frames.evaluate(() => {
        const foreign = document.getElementById("foreign");
        let foreignCssom;
        try { foreignCssom = foreign.sheet.cssRules.length; } catch (error) { foreignCssom = error.name; }
        return {crossOriginDocumentReadable: Boolean(document.getElementById("foreign-frame").contentDocument),
            sameOriginDocumentReadable: Boolean(document.getElementById("same").contentDocument), foreignCssom,
            foreignColor: getComputedStyle(document.getElementById("foreign-swatch")).backgroundColor,
            importColor: getComputedStyle(document.getElementById("import-swatch")).backgroundColor};
    });
    const frameTree = frames.frames().map((frame) => ({url: frame.url(), parent: frame.parentFrame()?.url() ?? null}));
    const frameOff = await capture();
    const directSiteRequests = requests.length;
    await frames.evaluate(renderer);
    await frames.evaluate(() => {
        globalThis.hookUrls = [];
        globalThis.DarkReader.setFetchMethod((url) => {
            globalThis.hookUrls.push(url);
            const resource = new URL(url);
            if (resource.origin !== location.origin || resource.pathname !== "/comparison-inner.css") {
                throw new Error("Diagnostic loader rejected this URL");
            }
            return fetch(resource);
        });
        globalThis.DarkReader.enable({});
    });
    await settle(frames);
    const frameActive = await capture();
    const hook = await frames.evaluate(() => globalThis.hookUrls);
    await frames.evaluate(() => globalThis.DarkReader.disable());
    await settle(frames);
    const frameAfter = await capture();
    const redirect = await frames.evaluate(async () => {
        const style = document.createElement("link");
        style.rel = "stylesheet";
        style.href = "/comparison-redirect.css";
        const original = new Promise((resolve) => {
            style.onload = () => resolve("load");
            style.onerror = () => resolve("error");
        });
        document.getElementById("foreign").replaceWith(style);
        const loaded = await original;
        let cssom;
        try { cssom = style.sheet.cssRules.length; } catch (error) { cssom = error.name; }
        const pageFetch = await fetch(style.href).then((response) => response.status, (error) => error.name);
        return {loaded, cssom, pageFetch, color: getComputedStyle(document.getElementById("foreign-swatch")).backgroundColor};
    });
    result.frames = {frameTree, frameOff, frameActive, frameAfter, hook, directSiteRequests, requests,
        responseEvidence: await Promise.all(responseEvidence), redirect};

    const cors = await context.newPage();
    await cors.goto("http://localhost:4173/fixture.html", {waitUntil: "load"});
    result.frames.corsOff = await cors.evaluate(async () => {
        const swatch = document.createElement("p");
        swatch.id = "import-swatch";
        swatch.textContent = "CORS-readable swatch";
        document.body.append(swatch);
        const stylesheet = document.createElement("link");
        stylesheet.id = "cors-readable-sheet";
        stylesheet.rel = "stylesheet";
        stylesheet.crossOrigin = "anonymous";
        stylesheet.href = "http://localhost:4174/comparison-inner.css?cors=1";
        const loaded = new Promise((resolve) => {
            stylesheet.onload = () => resolve(true);
            stylesheet.onerror = () => resolve(false);
        });
        document.head.append(stylesheet);
        return {loaded: await loaded, rules: stylesheet.sheet?.cssRules.length ?? null,
            color: getComputedStyle(swatch).backgroundColor};
    });
    await activate(cors);
    result.frames.corsActive = await cors.locator("#import-swatch").evaluate((swatch) => getComputedStyle(swatch).backgroundColor);
    await cors.evaluate(() => globalThis.DarkReader.disable());
    await settle(cors);
    result.frames.corsAfter = await cors.locator("#import-swatch").evaluate((swatch) => getComputedStyle(swatch).backgroundColor);
    await context.close();
} finally {
    await browser.close();
    await writeFile(path.join(outputPath, "observations.json"), JSON.stringify(result, null, 2) + "\n");
}
