import {readFile, writeFile} from "node:fs/promises";
import {createHash} from "node:crypto";
import {pathToFileURL} from "node:url";
import path from "node:path";
const [modules, artifact, output] = process.argv.slice(2);
const {webkit} = await import(pathToFileURL(path.join(modules, "playwright/index.mjs")));
const {default: {PNG}} = await import(pathToFileURL(path.join(modules, "pngjs/lib/png.js")));
const bundle = await readFile(artifact, "utf8");
const sha = (bytes) => createHash("sha256").update(bytes).digest("hex");
const url = "http://localhost:4174/fixture.html?comparison=1";
const browser = await webkit.launch();
const result = {renderer: sha(bundle), results: {}};
result.harness = sha(await readFile(new URL(import.meta.url)));
result.fixture = Object.fromEntries(await Promise.all([url, "/comparison.js", "/comparison.css"].map(async (entry) => {
    const resource = new URL(entry, url);
    const response = await fetch(resource);
    if (!response.ok) throw new Error(`Fixture response failed for ${resource.pathname}`);
    return [resource.pathname, sha(Buffer.from(await response.arrayBuffer()))];
})));
const staticCss = `
:root { color-scheme: dark; background: #17191d; color: #f3f4f6; }
article, section { background: #17191d; border-color: #a7b1bd; }
#charts { background: #fff; color: #242a33; }
#article-link { color: #8bcaff; }
#success { background: #163929; color: #bcf4cf; }
#error { background: #4d2525; color: #ffd1d0; }
input, button, select { background: #191d23; color: #f3f4f6; border-color: #a7b1bd; }
:focus-visible { outline-color: #a5d2ff; }
`;
const filterCss = `
html { background: #f6f4ef; filter: invert(1) hue-rotate(180deg); }
#media img, #media video, #photo-background, #charts { filter: hue-rotate(180deg) invert(1); }
`;
async function snapshot(page) {
    return page.evaluate(() => {
        const ids = ["article", "note", "article-link", "success", "error", "charts", "series-a", "series-b", "cssom", "photo-background"];
        const samples = Object.fromEntries(ids.map((id) => {
            const c = getComputedStyle(document.getElementById(id));
            return [id, {bg:c.backgroundColor, fg:c.color, boundary:c.borderTopColor, outline:c.outlineColor, stroke:c.stroke, filter:c.filter}];
        }));
        const root = document.getElementById("shadow").shadowRoot;
        return {samples, mode:document.documentElement.dataset.darkreaderMode ?? null,
            filter:getComputedStyle(document.documentElement).filter,
            adopted:getComputedStyle(root.getElementById("adopted")).backgroundColor,
            note:document.getElementById("note").value, focus:document.activeElement.id};
    });
}
async function media(page) {
    const values = [];
    for (const id of ["photo", "photo-background", "video", "series-canvas", "series-svg"]) {
        if (id === "video") {
            const frame = await page.locator("#video").evaluate((video) => ({time: video.currentTime, paused: video.paused}));
            if (!frame.paused || Math.abs(frame.time - 0.5) >= 0.01) throw new Error("Video moved from its reference frame");
        }
        const {data,width,height} = PNG.sync.read(await page.locator("#"+id).screenshot());
        const center = 4 * (Math.floor(height/2) * width + Math.floor(width/2));
        values.push([id, {sha256:sha(data), center:[...data.subarray(center,center+3)]}]);
    }
    return Object.fromEntries(values);
}
try {
    for (const [label, css] of Object.entries({off:null, stage:null, static:staticCss, filter:filterCss})) {
        const page = await browser.newPage({viewport:{width:1024,height:768},colorScheme:"light",deviceScaleFactor:1});
        await page.goto(url);
        await page.waitForFunction(() => Math.abs(Number(document.getElementById("video").dataset.frame) - .5) < .01, undefined, {timeout:4000});
        let sheet;
        if (css) sheet = await page.addStyleTag({content:css});
        if (label === "stage") {
            await page.evaluate(bundle);
            await page.evaluate(() => globalThis.DarkReader.enable({}));
            await page.waitForFunction(() => document.documentElement.dataset.darkreaderMode === "dynamic");
        }
        await page.keyboard.press("Tab");
        const before = await snapshot(page);
        const pixels = await media(page);
        await page.locator("#site-action").click();
        await page.waitForFunction(() => document.getElementById("sequence").value === "1: loaded");
        await page.evaluate(() => new Promise((resolve) => setTimeout(resolve, 500)));
        const changed = await snapshot(page);
        await page.locator("#note").fill("retained note");
        const beforeRemoval = await snapshot(page);
        if (sheet) await sheet.evaluate((node) => node.remove());
        if (label === "stage") await page.evaluate(() => globalThis.DarkReader.disable());
        await page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))));
        const restored = await snapshot(page);
        result.results[label] = {before,changed,beforeRemoval,restored,pixels};
        await page.close();
    }
} finally {
    await browser.close();
    await writeFile(output, JSON.stringify(result,null,2)+"\n");
}
