/* global performance, requestAnimationFrame */
import {execFileSync} from "node:child_process";
import {createHash} from "node:crypto";
import {readFile, writeFile} from "node:fs/promises";
import path from "node:path";
import {setTimeout as wait} from "node:timers/promises";
import {pathToFileURL} from "node:url";

const [modules, rendererPath, outputPath] = process.argv.slice(2);
if (!modules || !rendererPath || !outputPath) {
    throw new Error("Supply tool modules, renderer bundle and output JSON path.");
}
const {webkit} = await import(pathToFileURL(path.join(modules, "playwright/index.mjs")).href);
const renderer = await readFile(rendererPath, "utf8");
const startUrl = "http://localhost:4174/fixture.html?comparison=1";
const cacheRoot = path.dirname(webkit.executablePath());
const result = {renderer: createHash("sha256").update(renderer).digest("hex"), browserBuild: path.basename(cacheRoot), conditions: {}};
result.fixture = Object.fromEntries(await Promise.all([startUrl, "/comparison.js", "/comparison.css"].map(async (entry) => {
    const url = new URL(entry, startUrl);
    const response = await globalThis.fetch(url);
    if (!response.ok) throw new Error(`Fixture request failed with ${response.status} for ${url.pathname}`);
    return [url.pathname, createHash("sha256").update(Buffer.from(await response.arrayBuffer())).digest("hex")];
})));

function processes() {
    return execFileSync("/bin/ps", ["-axo", "pid=,ppid=,rss=,time=,comm="], {encoding: "utf8"})
        .trim().split("\n").map((line) => {
            const [pid, parent, rss, time, ...command] = line.trim().split(/\s+/);
            const cpuSeconds = time.split(":").reduce((total, part) => total * 60 + Number(part), 0);
            return {pid: Number(pid), parent: Number(parent), rssKiB: Number(rss), cpuSeconds, command: command.join(" ")};
        });
}

function snapshot(root, preexisting) {
    const rows = processes();
    const tree = new Set([root]);
    for (let size = 0; size !== tree.size;) {
        size = tree.size;
        rows.filter(({parent}) => tree.has(parent)).forEach(({pid}) => tree.add(pid));
    }
    const selected = rows.flatMap(({pid, parent, rssKiB, cpuSeconds, command}) => {
        let role = tree.has(pid) ? "harness-browser" : null;
        if (pid === root) role = "launcher";
        if (!preexisting.has(pid) && command.startsWith(cacheRoot + "/")) {
            const service = /\/com\.apple\.WebKit\.(\w+)\.xpc\//.exec(command);
            if (service) role = service[1];
        }
        return role ? [{pid, parent, role, rssKiB, cpuSeconds}] : [];
    });
    return {at: Date.now(), processes: selected};
}

async function open(context, enabled) {
    const page = await context.newPage();
    const start = performance.now();
    await page.goto(startUrl, {waitUntil: "commit"});
    await page.waitForFunction(() => document.documentElement.dataset.fixtureReady === "true");
    const readyMs = performance.now() - start;
    if (enabled) {
        await page.evaluate(renderer);
        await page.evaluate(() => globalThis.DarkReader.enable({}));
        await page.waitForFunction(() => document.documentElement.dataset.darkreaderMode === "dynamic");
    }
    const paint = await page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => {
        requestAnimationFrame(() => resolve(performance.getEntriesByType("paint").map(({name, startTime}) => ({name, startTime}))));
    })));
    return {page, timing: {readyMs, twoFrameMs: performance.now() - start, paint}};
}

for (const name of ["off", "candidate"]) {
    const enabled = name === "candidate";
    const preexisting = new Set(processes().map(({pid}) => pid));
    const server = await webkit.launchServer();
    const root = server.process().pid;
    const browser = await webkit.connect(server.wsEndpoint());
    try {
        const condition = result.conditions[name] = {loads: [], samples: []};
        const context = await browser.newContext({viewport: {width: 1024, height: 768}, deviceScaleFactor: 1,
            colorScheme: "light", locale: "en-US"});
        let page;
        for (let i = 0; i < 4; i++) {
            await page?.close();
            const run = await open(context, enabled);
            page = run.page;
            condition.loads.push(run.timing);
        }
        const sample = (phase, second) => condition.samples.push({phase, second, ...snapshot(root, preexisting)});
        sample("baseline", 0);
        const start = performance.now();
        const action = [];
        for (let i = 1; i <= 30; i++) {
            const actionStart = performance.now();
            await page.locator("#site-action").click();
            await page.waitForFunction((step) => document.getElementById("sequence").value === step + ": loaded", i);
            const inPage = await page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => {
                resolve(performance.now());
            })));
            action.push({automationMs: performance.now() - actionStart, inPageFrame: inPage});
            await wait(Math.max(0, start + 1000 * i - performance.now()));
            sample("active", i);
        }
        condition.actions = action;
        for (const phase of ["idle", "afterDisable"]) {
            if (phase === "afterDisable" && enabled) await page.evaluate(() => globalThis.DarkReader.disable());
            const start = performance.now();
            for (let i = 1; i <= 30; i++) {
                await wait(Math.max(0, start + 1000 * i - performance.now()));
                sample(phase, i);
            }
        }
        await context.close();
    } finally {
        await browser.close();
        await server.close();
        await writeFile(outputPath, JSON.stringify(result) + "\n");
    }
}
