import assert from "node:assert/strict";
import { mkdir, mkdtemp, readFile, rm } from "node:fs/promises";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { fileURLToPath } from "node:url";
import { runInNewContext } from "node:vm";
import { stageMarkerPackage } from "../scripts/marker-only.mjs";

let directory, script;
before(async () => {
    const build = fileURLToPath(new URL("../.build/", import.meta.url));
    await mkdir(build, {recursive: true});
    directory = await mkdtemp(join(build, "marker-content-test-"));
    await stageMarkerPackage(directory);
    const extension = join(directory, "mv3-marker-only/extension");
    const manifest = JSON.parse(await readFile(join(extension, "manifest.json")));
    const [entry] = manifest.content_scripts[0].js;
    script = await readFile(join(extension, entry), "utf8");
});
after(async () => { if (directory) await rm(directory, {recursive: true, force: true}); });

function events() {
    const listeners = new Map();
    return {
        addEventListener(name, fn) {
            if (!listeners.has(name)) listeners.set(name, []);
            listeners.get(name).push(fn);
        },
        fire(name, data = {}) { for (const fn of listeners.get(name) ?? []) fn(data); },
    };
}

function sheet(scheme = "") {
    return {media: {mediaText: ""}, cssRules: [{type: 1, selectorText: ":root", style: {getPropertyValue: () => scheme}}]};
}

const settled = () => new Promise(resolve => setImmediate(resolve));
const lab = "http://127.0.0.1:56712/page.html?theme=light&inventory=1";
function fixture(href = lab, controls = {}) {
    const location = new URL(href);
    const win = events(), button = {}, ports = [];
    let mutate, poll, systemChange, observing = false, cssReads = 0;
    const media = {matches: true, addListener(fn) { systemChange = fn; }};
    const nodes = [], constructed = [], a = sheet(), b = sheet();
    const adopted = [a, b], adoptionWrites = [];
    const doc = Object.assign(events(), {
        readyState: "loading", documentElement: {}, styleSheets: [sheet("light")],
        getElementById: id => id === "sample" ? button : null,
        querySelectorAll() { cssReads++; return []; }, defaultView: win,
        createElement(tag) {
            assert.equal(tag, "style");
            const node = {ownerDocument: doc, isConnected: false, sheet: null, remove() {
                this.isConnected = false;
                if (nodes.includes(this)) nodes.splice(nodes.indexOf(this), 1);
                if (doc.styleSheets.includes(this.sheet)) doc.styleSheets.splice(doc.styleSheets.indexOf(this.sheet), 1);
            }};
            return node;
        },
        head: {append(node) {
            node.isConnected = true;
            node.sheet = {...sheet(), ownerNode: node};
            doc.styleSheets.push(node.sheet);
            nodes.push(node);
        }},
    });
    // The getter returns a live list. Assigning a sequence replaces its entries while
    // references held by the page continue to point to the same list.
    Object.defineProperty(adopted, "push", {value(...sheets) {
        controls.beforeAdoptionWrite?.();
        adoptionWrites.push("push");
        return Array.prototype.push.apply(this, sheets);
    }});
    Object.defineProperty(doc, "adoptedStyleSheets", {
        get() { return adopted; },
        set(value) {
            const entries = Array.from(value);
            controls.beforeAdoptionWrite?.();
            adoptionWrites.push("set");
            adopted.splice(0, adopted.length, ...entries);
        },
    });
    win.getComputedStyle = () => {
        const applied = nodes.length || doc.adoptedStyleSheets.some(item => item.css?.includes("color: rgb(224, 244, 255)"));
        return {color: applied ? "rgb(224, 244, 255)" : "rgb(24, 35, 50)",
            backgroundColor: applied ? "rgb(24, 26, 27)" : "rgb(250, 250, 250)"};
    };
    win.top = win;
    const requests = [];
    const runtime = {async sendMessage(request) {
        assert.equal(request.type, "register-document");
        requests.push(request);
        if (controls.register) return controls.register(request);
        const ownPort = ports.find(p => p.challenge === request.challenge && p.name === `probe-document:${request.connection}`);
        if (!ownPort) return undefined;
        return {...request, type: "registered", instance: ownPort.instance,
            diagnostics: Object.hasOwn(controls, "diagnostics") ? controls.diagnostics : {
                workerAlias: "W-0123abcd", tabAlias: "T-0123abcd-2", documentAlias: "D-0123abcd-7",
                connectionAlias: "C-0123abcd-4", registrationAlias: "R-0123abcd-9",
            }};
    }, connect({name}) {
        assert.match(name, /^probe-document:[0-9a-f]{32}$/);
        let receive, disconnect;
        const port = {
            name, connection: name.slice("probe-document:".length), challenge: crypto.randomUUID().replaceAll("-", ""), instance: `worker-${ports.length}`,
            rows: [], onMessage: {addListener(fn) { receive = fn; }}, onDisconnect: {addListener(fn) { disconnect = fn; }},
            postMessage(message) {
                assert.ok(["ready", "report", "trace"].includes(message.type));
                assert.match(message.registration, /^[a-f0-9]{32}$/);
                assert.match(message.connection, /^[a-f0-9]{32}$/);
                assert.equal(message.instance, port.instance);
                if (message.type !== "ready") {
                    assert.equal(message.connection, port.rows[0].connection);
                    assert.equal(message.registration, port.rows[0].registration);
                }
                port.rows.push(message);
                controls.post?.(message);
            },
            disconnect() { if (!controls.delayDisconnect) disconnect(); },
            notifyDisconnect() { disconnect(); },
            deliver(message) { receive(message); },
            decide(revision, enabled = true, extra = {}) {
                const authority = port.rows.find(row => row.type === "ready");
                receive({...authority, type: "decision", revision, enabled, renderer: "marker", privileged: false,
                    reason: "preview", inputRevision: port.report()?.inputRevision, ...extra});
            },
            report() { return port.rows.findLast(row => row.type === "report"); },
        };
        ports.push(port);
        if (!controls.manual) queueMicrotask(() => port.deliver({type: "challenge", connection: port.connection, challenge: port.challenge}));
        return port;
    }};
    const world = {window: win, document: doc, location, URL, DOMException, performance, crypto, browser: {runtime},
        CSSStyleSheet: class {
            constructor() { Object.assign(this, sheet()); constructed.push(this); }
            replaceSync(css) {
                this.css = css;
                if (css.includes("color-scheme: dark")) this.cssRules = sheet("dark").cssRules;
                controls.replace?.();
            }
        },
        MutationObserver: class {
            constructor(fn) { mutate = fn; }
            observe() { observing = true; }
            disconnect() { observing = false; }
        },
        matchMedia: query => query === "not all" ? {matches: false} : media, setInterval(fn) { poll = fn; },
    };
    runInNewContext(script, world, {contextCodeGeneration: {strings: false, wasm: false}, timeout: 3000});
    doc.readyState = "interactive";
    doc.fire("DOMContentLoaded");
    return {doc, win, world, location, ports, requests, a, b, nodes, constructed, controls, adoptionWrites, sample: (trusted = true) =>
        doc.fire("click", {isTrusted: trusted, target: button}), mutate: () => { if (observing) mutate([]); }, poll: () => poll?.(),
        observing: () => observing, cssReads: () => cssReads,
        system(matches) { media.matches = matches; systemChange?.(); }, traces: () => structuredClone(world.safariProbeObservations()),
        diagnostics: () => structuredClone(world.safariProbeDiagnostics())};
}

async function readyFixture(...args) {
    const f = fixture(...args);
    await settled();
    return f;
}

test("the packaged marker keeps its identity after a site reorder and a fresh equivalent decision", async () => {
    const f = await readyFixture(`${lab}&csp=strict`);
    const [p] = f.ports;
    assert.equal(p.report().nativeDark, "light");
    p.decide(1);
    const [m] = f.constructed, c = sheet();
    assert.deepEqual(Array.from(f.doc.adoptedStyleSheets), [f.a, f.b, m]);
    assert.match(m.css, /224, 244, 255/);
    assert.match(m.css, /24, 26, 27/);
    assert.equal(f.traces().findLast(row => row.event === "marker-root-style").fields.result, "applied");
    const order = [f.b, m, c, f.a];
    f.doc.adoptedStyleSheets = order;
    f.mutate(); f.poll(); p.decide(2); p.decide(1, false);
    assert.deepEqual(Array.from(f.doc.adoptedStyleSheets), order);
    assert.deepEqual(f.adoptionWrites, ["push", "set"]);
    assert.equal(f.constructed.length, 1);
    assert.equal(p.rows.filter(row => row.type === "report").length, 1);
    // A duplicate site sheet and a duplicate marker exercise removal by exact reference.
    f.doc.adoptedStyleSheets.push(f.b, m);
    p.decide(3, false);
    const afterFirst = f.doc.adoptedStyleSheets;
    assert.deepEqual(Array.from(afterFirst), [f.b, c, f.a, f.b]);
    f.sample(false); f.sample(); f.sample();
    assert.equal(f.doc.adoptedStyleSheets, afterFirst);
    assert.deepEqual(f.traces().filter(row => row.event === "marker-removal").map(({fields}) =>
        [fields.revision, fields.generation, fields.pass, fields.before, fields.remaining]), [[1, 1, 1, 2, 0], [1, 1, 2, 0, 0]]);
});

test("attachment appends to the live document list and cleanup assigns only surviving sheets", async () => {
    const f = await readyFixture(), [p] = f.ports;
    const live = f.doc.adoptedStyleSheets, site = sheet();
    f.controls.beforeAdoptionWrite = () => {
        f.controls.beforeAdoptionWrite = undefined;
        live.push(site);
    };
    p.decide(1);
    const [marker] = f.constructed;
    assert.deepEqual(Array.from(live), [f.a, f.b, site, marker]);
    assert.deepEqual(f.adoptionWrites, ["push", "push"]);
    p.decide(2, false);
    f.sample();
    assert.equal(f.doc.adoptedStyleSheets, live);
    assert.deepEqual(Array.from(live), [f.a, f.b, site]);
    assert.deepEqual(f.adoptionWrites, ["push", "push", "set"]);
});

test("the same package selects inline only for one exact marker=inline and removes its own node", async () => {
    for (const query of ["&csp=strict&marker=inline", "&marker=inline-other", "&marker=inline&marker=other"]) {
        const f = await readyFixture(lab + query);
        const [p] = f.ports;
        const site = sheet();
        f.doc.styleSheets.push(site);
        p.decide(1);
        if (query.endsWith("csp=strict&marker=inline")) {
            const [node] = f.nodes;
            assert.match(node.textContent, /:root/);
            assert.equal(f.constructed.length, 0);
            node.sheet.cssRules = sheet("dark").cssRules;
            f.mutate();
            assert.equal(f.nodes[0], node);
            assert.equal(p.report().inputRevision, 1);
        } else assert.equal(f.constructed.length, 1);
        p.decide(2, false);
        assert.equal(f.nodes.length, 0);
        assert.ok(f.doc.styleSheets.includes(site));
        assert.deepEqual(Array.from(f.doc.adoptedStyleSheets), [f.a, f.b]);
    }
    assert.equal((await readyFixture(lab.replace("56712", "56714"))).ports.length, 0);
});

test("ordinary and adopted inventory changes invalidate every input transition, including unknown", async () => {
    const f = await readyFixture(), [p] = f.ports;
    p.decide(1);
    const [owned] = f.constructed;
    owned.cssRules = sheet("dark").cssRules;
    f.poll();
    assert.equal(p.report().inputRevision, 1);
    const dark = sheet("dark");
    f.doc.styleSheets.push(dark);
    f.mutate();
    assert.deepEqual([p.report().nativeDark, p.report().inputRevision], ["unknown", 2]);
    p.decide(2, true, {inputRevision: 1});
    assert.equal(f.constructed.length, 1);
    assert.ok(!f.doc.adoptedStyleSheets.includes(owned));
    // Unknown is a reported input. The background can issue a fresh preview for it.
    p.decide(3);
    assert.equal(f.constructed.length, 2);
    f.doc.styleSheets.splice(0, 1);
    f.poll();
    assert.equal(p.report().nativeDark, "dark");
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
    p.decide(4);
    f.doc.styleSheets = [];
    const adoptedLight = sheet("light");
    f.doc.adoptedStyleSheets.push(adoptedLight);
    f.poll();
    assert.equal(p.report().nativeDark, "light");
    assert.deepEqual(Array.from(f.doc.adoptedStyleSheets), [f.a, f.b, adoptedLight]);
    p.decide(5);
    adoptedLight.cssRules = dark.cssRules;
    f.poll();
    assert.equal(p.report().nativeDark, "dark");
    p.decide(6);
    f.win.top = {};
    f.system(false);
    assert.equal(p.report().systemDark, false);
    assert.deepEqual(Array.from(f.doc.adoptedStyleSheets), [f.a, f.b, adoptedLight]);
});

test("a denial or local input change during preparation prevents attachment", async () => {
    for (const change of ["deny", "sheet"]) {
        const f = await readyFixture(), [p] = f.ports;
        f.controls.post = message => {
            if (message.fields?.result !== "prepared") return;
            if (change === "deny") p.decide(2, false);
            else f.doc.adoptedStyleSheets.push(sheet("dark"));
        };
        p.decide(1);
        assert.ok(!f.doc.adoptedStyleSheets.includes(f.constructed[0]));
        assert.equal(f.traces().some(row => row.event === "marker-inserted"), false);
        if (change === "sheet") assert.equal(p.report().nativeDark, "unknown");
    }
});

test("nested eligible and disabled revisions drain in order without removing the newest handle", async () => {
    const f = await readyFixture(), [p] = f.ports;
    f.controls.post = message => {
        if (message.event === "marker-inserted" && message.fields.revision === 1) p.decide(2, false);
        if (message.event === "marker-removal" && message.fields.pass === 1) p.decide(3);
    };
    p.decide(1);
    const [old, fresh] = f.constructed;
    assert.ok(!f.doc.adoptedStyleSheets.includes(old));
    assert.deepEqual(Array.from(f.doc.adoptedStyleSheets), [f.a, f.b, fresh]);
    p.decide(2, false);
    f.sample();
    assert.equal(f.doc.adoptedStyleSheets.at(-1), fresh);
});

test("port restart, history, pagehide and same-URL replacement admit only fresh document decisions", async () => {
    const f = await readyFixture(), [old] = f.ports;
    const first = old.rows[0];
    assert.match(first.registration, /^[a-f0-9]{32}$/);
    old.decide(10);
    old.disconnect();
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
    f.win.fire("focus");
    const restarted = f.ports.at(-1);
    await settled();
    assert.equal(restarted.rows[0].registration, first.registration);
    assert.notEqual(restarted.rows[0].connection, first.connection);
    restarted.decide(1);
    const current = f.doc.adoptedStyleSheets.at(-1);
    old.decide(999, false);
    restarted.deliver({...first, type: "decision", revision: 100, enabled: false});
    assert.equal(f.doc.adoptedStyleSheets.at(-1), current);
    f.location.hash = "section";
    restarted.decide(2);
    assert.equal(f.ports.length, 3);
    const history = f.ports.at(-1);
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
    await settled();
    history.decide(1);
    f.win.fire("pagehide");
    assert.equal(f.observing(), false);
    history.decide(2);
    f.win.fire("focus");
    assert.equal(f.ports.length, 3);
    f.win.fire("pageshow");
    await settled();
    assert.equal(f.observing(), true);
    const restored = f.ports.at(-1);
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
    restored.decide(1);
    const replacement = await readyFixture(f.location.href);
    f.world.document = replacement.doc;
    replacement.ports[0].decide(1);
    const replacementList = replacement.doc.adoptedStyleSheets;
    restored.decide(90, true);
    restored.decide(91, false);
    f.poll();
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
    assert.equal(replacement.doc.adoptedStyleSheets, replacementList);
    assert.deepEqual(Array.from(replacementList), [replacement.a, replacement.b, replacement.constructed[0]]);
    assert.deepEqual(replacement.adoptionWrites, ["push"]);
    assert.notEqual(replacement.ports[0].rows[0].registration, first.registration);
});

test("the trusted second removal can find only the retired sheet in the live document list", async () => {
    const f = await readyFixture(), [p] = f.ports;
    p.decide(1);
    const [m] = f.constructed;
    // The site drops M before pause and later readopts it alongside a different sheet.
    f.doc.adoptedStyleSheets = [f.b, f.a];
    p.decide(2, false);
    const site = sheet();
    f.doc.adoptedStyleSheets.push(site, m, m);
    f.sample(false);
    assert.equal(f.doc.adoptedStyleSheets.length, 5);
    f.sample();
    assert.deepEqual(Array.from(f.doc.adoptedStyleSheets), [f.b, f.a, site]);
    assert.deepEqual(f.traces().filter(row => row.event === "marker-removal").map(({fields}) =>
        [fields.pass, fields.before, fields.remaining]), [[1, 0, 0], [2, 2, 0]]);
});

test("unreadable sources report unknown and a failed preparation leaves site sheets alone", async () => {
    const f = await readyFixture(), [p] = f.ports;
    const opaque = sheet("dark");
    Object.defineProperty(opaque, "cssRules", {get() { throw new DOMException("private URL", "SecurityError"); }});
    f.doc.adoptedStyleSheets.push(opaque);
    f.poll();
    assert.equal(p.report().nativeDark, "unknown");
    assert.equal(f.traces().findLast(row => row.event === "native-dark-read").fields.reason, "unreadable");
    f.controls.replace = () => { throw new DOMException("private URL", "NotAllowedError"); };
    p.decide(1);
    assert.deepEqual(Array.from(f.doc.adoptedStyleSheets), [f.a, f.b, opaque]);
    const error = f.traces().find(row => row.event === "render-error");
    assert.equal(error.fields.stage, "replace");
    assert.equal(error.fields.errorClass, "NotAllowedError");
    assert.ok(!JSON.stringify(f.traces()).includes("private URL"));
    f.controls.replace = undefined;
    p.decide(2);
    assert.equal(f.doc.adoptedStyleSheets.length, 4);
});

test("the packaged entry and the inventory page sample the same reordered sheet through both removals", async () => {
    const f = await readyFixture(), [p] = f.ports;
    const records = [];
    const buttons = {sample: events(), reorder: events(), dark: events()};
    const lightLink = {
        get media() { return f.doc.styleSheets[0].media.mediaText; },
        set media(value) { f.doc.styleSheets[0].media.mediaText = value; },
    };
    const nodes = {...buttons, "site-swatch": {}, "sheet-a": lightLink, samples: {append(line) { records.push(JSON.parse(line)); }}};
    f.doc.getElementById = id => nodes[id];
    f.doc.querySelectorAll = selector => selector === "style" ? f.nodes : [];
    f.doc.adoptedStyleSheets = [];
    const page = await readFile(new URL("../fixtures/marker-inventory.js", import.meta.url), "utf8");
    runInNewContext(page, {document: f.doc, location: f.location, CSSStyleSheet: f.world.CSSStyleSheet,
        performance, URLSearchParams, getComputedStyle: f.win.getComputedStyle});
    const click = name => {
        const event = {target: buttons[name], isTrusted: true};
        buttons[name].fire("click", event);
        f.doc.fire("click", event);
        return records.at(-1);
    };
    assert.deepEqual(records[0].order, ["A", "B"]);
    p.decide(1);
    assert.deepEqual(click("sample").order, ["A", "B", "M"]);
    assert.deepEqual(click("reorder").order, ["B", "M", "C", "A"]);
    f.mutate();
    p.decide(2);
    assert.deepEqual(click("sample").order, ["B", "M", "C", "A"]);
    p.decide(3, false);
    assert.deepEqual(click("sample").order, ["B", "C", "A"]);
    assert.deepEqual(click("sample").order, ["B", "C", "A"]);
    assert.deepEqual(f.traces().filter(row => row.event === "marker-removal").map(({fields}) =>
        [fields.generation, fields.pass, fields.before, fields.remaining]), [[1, 1, 1, 0], [1, 2, 0, 0]]);
    p.decide(4);
    click("dark");
    f.mutate();
    assert.equal(p.report().nativeDark, "dark");
    assert.deepEqual(click("sample").order, ["B", "C", "A", "D"]);
});

test("a failed port send prevents attachment or retires the active marker before disconnect delivery", async () => {
    for (const active of [false, true]) {
        const f = await readyFixture(lab, {delayDisconnect: true}), [failed] = f.ports;
        const adopted = f.doc.adoptedStyleSheets;
        if (active) failed.decide(1);
        f.controls.post = message => {
            if (active ? message.event === "content-decision" : message.fields?.result === "prepared") {
                throw new Error("disconnected");
            }
        };
        failed.decide(active ? 2 : 1);
        assert.deepEqual(f.adoptionWrites, active ? ["push", "set"] : []);
        assert.deepEqual(Array.from(adopted), [f.a, f.b]);
        assert.equal(f.observing(), false);
        const reads = f.cssReads();
        failed.decide(3);
        f.poll(); f.mutate(); f.system(false);
        assert.equal(f.cssReads(), reads);
        f.controls.post = undefined;
        f.win.fire("focus");
        const fresh = f.ports.at(-1);
        assert.notEqual(fresh, failed);
        await settled();
        fresh.decide(1);
        failed.notifyDisconnect();
        assert.equal(f.observing(), true);
        assert.equal(adopted.at(-1), f.constructed.at(-1));
    }
});

test("a late error from a reentrant send cannot drop the replacement port", async () => {
    const f = await readyFixture(), [old] = f.ports;
    f.controls.post = message => {
        if (message.fields?.result !== "prepared") return;
        f.controls.post = undefined;
        old.notifyDisconnect();
        f.win.fire("focus");
        // The replacement cannot accept a decision until its own ordinary reply arrives.
        throw new Error("old port closed");
    };
    old.decide(1);
    assert.equal(f.ports.length, 2);
    await settled();
    f.ports.at(-1).decide(1);
    assert.equal(f.observing(), true);
    assert.equal(f.constructed.length, 2);
    assert.deepEqual(Array.from(f.doc.adoptedStyleSheets), [f.a, f.b, f.constructed[1]]);
});

test("out-of-scope paths and credentials never start observation, and the calibration frame still connects", async () => {
    for (const href of [lab.replace("/page.html", "/other.html"), lab.replace("127.0.0.1", "user:pass@127.0.0.1"),
        lab.replace("56712", "56713")]) {
        const f = await readyFixture(href);
        f.poll(); f.system(false); f.win.fire("focus");
        assert.equal(f.ports.length, 0);
        assert.equal(f.observing(), false);
        assert.equal(f.cssReads(), 0);
    }
    const frame = await readyFixture("http://localhost:56712/frame.html");
    assert.equal(frame.ports.length, 1);
    assert.equal(frame.ports[0].report().nativeDark, "light");
});

test("out-of-scope history and rejected connections stop CSS sampling until a new fixture connection", async () => {
    const rejected = await readyFixture(lab, {post(message) { if (message.type === "ready") throw new Error("rejected"); }});
    rejected.poll(); rejected.system(false);
    assert.equal(rejected.cssReads(), 0);
    assert.equal(rejected.observing(), false);
    const f = await readyFixture(), [old] = f.ports;
    old.decide(1);
    const reads = f.cssReads();
    f.location.pathname = "/unrelated";
    f.poll(); f.win.fire("popstate"); f.system(false); f.mutate(); f.win.fire("focus");
    old.decide(2);
    assert.equal(f.cssReads(), reads);
    assert.equal(f.observing(), false);
    assert.equal(f.ports.length, 1);
    assert.deepEqual(Array.from(f.doc.adoptedStyleSheets), [f.a, f.b]);
    f.location.href = lab;
    f.win.fire("popstate");
    const fresh = f.ports.at(-1);
    assert.notEqual(fresh, old);
    await settled();
    assert.equal(fresh.report().systemDark, false);
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
    fresh.decide(1);
    assert.equal(f.doc.adoptedStyleSheets.length, 3);
    fresh.notifyDisconnect();
    const disconnectedReads = f.cssReads();
    f.poll(); f.system(true); f.doc.fire("DOMContentLoaded"); f.win.fire("load");
    assert.equal(f.cssReads(), disconnectedReads);
    assert.equal(f.observing(), false);
});

test("foreign deliveries are exported only after registration with sanitized receiver aliases", async () => {
    const f = fixture(lab, {manual: true}), [port] = f.ports;
    const other = await readyFixture();
    const foreign = other.ports[0].rows[0];
    const delivery = { ...foreign, type: "decision", revision: 500, enabled: true, renderer: "marker", inputRevision: 1 };
    port.deliver(delivery);
    port.deliver({type: "challenge", connection: foreign.connection, challenge: other.ports[0].challenge});
    port.deliver({type: "challenge", connection: foreign.connection, challenge: other.ports[0].challenge});
    await settled();
    assert.equal(f.requests.length, 0);
    assert.deepEqual(port.rows, []);
    assert.equal(f.observing(), false);
    assert.equal(f.cssReads(), 0);
    assert.equal(f.constructed.length, 0);

    port.deliver({type: "challenge", connection: port.connection, challenge: port.challenge});
    await settled();
    assert.equal(port.rows[0].type, "ready");
    port.decide(2);
    const [owned] = f.constructed;
    const before = port.rows.length;
    port.deliver({...delivery, enabled: false});
    port.deliver({...delivery, type: "https://private.invalid/should-never-be-retained", revision: "secret"});
    assert.equal(port.rows.length, before + 2, "only the two post-registration rejections are sent to the worker");
    assert.equal(f.doc.adoptedStyleSheets.at(-1), owned);
    const rejected = f.traces().filter(row => row.event === "foreign-delivery-rejected");
    assert.deepEqual(rejected.map(row => [row.fields.type, row.fields.revision]), [
        ["decision", 500], ["decision", 500], ["other", undefined],
    ]);
    assert.equal(rejected[0].fields.workerAlias, undefined, "pre-registration evidence has no trusted identity");
    for (const row of rejected.slice(1)) {
        assert.equal(row.fields.workerAlias, "W-0123abcd");
        assert.equal(row.fields.tabAlias, "T-0123abcd-2");
        assert.equal(row.fields.documentAlias, "D-0123abcd-7");
        assert.equal(row.fields.connectionAlias, "C-0123abcd-4");
        assert.equal(row.fields.registrationAlias, "R-0123abcd-9");
    }
    assert.equal(port.rows.filter(row => row.type === "trace" && row.event === "foreign-delivery-rejected").length, 2);
    assert.ok(!JSON.stringify(rejected).includes(foreign.connection));
    port.decide(3, false);
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
    port.decide(4);
    assert.equal(f.doc.adoptedStyleSheets.length, 3);
});

test("missing authority and contradictory authority retire only the current marker binding", async () => {
    for (const override of [{connection: undefined}, {registration: undefined}, {instance: undefined},
        {instance: "another-worker"}, {registration: "e".repeat(32)}]) {
        const f = await readyFixture(), [port] = f.ports;
        port.decide(1);
        assert.equal(f.doc.adoptedStyleSheets.length, 3);
        port.decide(2, true, override);
        assert.equal(f.doc.adoptedStyleSheets.length, 2);
        assert.equal(f.observing(), false);
        assert.ok(f.traces().some(row => row.event === "receiver-binding-retired-uncertain"),
            "uncertain receiver identity has a distinct local record");
        assert.equal(f.traces().some(row => row.event === "foreign-delivery-rejected"), false,
            "an authority failure is not mislabeled as an identifiable foreign delivery");
        port.decide(3);
        assert.equal(f.doc.adoptedStyleSheets.length, 2);
        f.win.fire("focus"); await settled();
        const fresh = f.ports.at(-1);
        assert.notEqual(fresh.rows[0].connection, port.rows[0].connection);
        fresh.decide(1);
        assert.equal(f.doc.adoptedStyleSheets.length, 3);
    }
});

test("two distinct challenges for the same nonce retire a pending registration", async () => {
    const f = fixture(lab, {manual: true, register: request => ({...request, type: "registered", instance: "worker-0"})});
    const [port] = f.ports;
    for (const challenge of [port.challenge, "f".repeat(32)]) port.deliver({type: "challenge", connection: port.connection, challenge});
    await settled();
    assert.equal(f.requests.length, 1);
    assert.deepEqual(port.rows, []);
    assert.equal(f.cssReads(), 0);
    assert.equal(f.observing(), false);
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
});

test("a late ordinary reply cannot revive a closed port or replace a fresh binding", async () => {
    const pending = Promise.withResolvers();
    const f = fixture(lab, {register: () => pending.promise});
    await settled();
    const [old] = f.ports, [request] = f.requests;
    old.notifyDisconnect();
    f.controls.register = undefined;
    f.win.fire("focus"); await settled();
    const fresh = f.ports.at(-1);
    fresh.decide(3);
    const marker = f.doc.adoptedStyleSheets.at(-1);
    pending.resolve({...request, type: "registered", instance: old.instance});
    await settled();
    assert.deepEqual(old.rows, []);
    old.decide(999, false);
    assert.equal(f.doc.adoptedStyleSheets.at(-1), marker);
    fresh.decide(4, false);
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
});

test("registration requires a correlated ordinary reply even when the port delivers a positive shape", async () => {
    for (const changes of [{registration: "e".repeat(32)}, {connection: "f".repeat(32)},
        {challenge: "unrelated"}, {instance: ""}]) {
        const f = fixture(lab, {manual: true, register: request => ({
            ...request, type: "registered", instance: "worker-0", ...changes,
        })});
        const [port] = f.ports;
        port.deliver({type: "challenge", connection: port.connection, challenge: port.challenge});
        await settled();
        assert.deepEqual(port.rows, []);
        port.deliver({...f.requests[0], type: "registered", instance: "worker-0"});
        port.decide(1);
        assert.equal(f.cssReads(), 0);
        assert.equal(f.constructed.length, 0);
        assert.equal(f.observing(), false);
    }
});

test("an established receiver ignores a foreign challenge and retires immediately on a conflicting local challenge", async () => {
    const f = await readyFixture(), [port] = f.ports;
    const other = await readyFixture(), [foreign] = other.ports;
    port.decide(1);
    const marker = f.doc.adoptedStyleSheets.at(-1);
    port.deliver({type: "challenge", connection: foreign.connection, challenge: foreign.challenge});
    assert.equal(f.requests.length, 1);
    assert.equal(f.doc.adoptedStyleSheets.at(-1), marker);
    port.decide(2, false);
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
    port.decide(3);
    port.deliver({type: "challenge", connection: port.connection, challenge: foreign.challenge});
    assert.equal(f.requests.length, 1);
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
    assert.equal(f.observing(), false);
    port.decide(4);
    assert.equal(f.doc.adoptedStyleSheets.length, 2);
});

test("focus retries a sole unsuccessful ordinary registration with a fresh connection", async () => {
    for (const register of [() => undefined, () => Promise.reject(new Error("unavailable"))]) {
        const f = await readyFixture(lab, {register, delayDisconnect: true});
        const [old] = f.ports, [request] = f.requests;
        assert.deepEqual(old.rows, []);
        f.controls.register = undefined;
        f.win.fire("focus");
        await settled();
        assert.equal(f.ports.length, 2);
        const fresh = f.ports[1];
        assert.equal(fresh.rows[0].registration, request.registration);
        assert.notEqual(fresh.rows[0].connection, request.connection);
        fresh.decide(1);
        assert.equal(f.constructed.length, 1);
    }
});

test("the inspector snapshot ties receiver acceptance and computed marker state to sanitized aliases", async () => {
    const f = await readyFixture(lab, {diagnostics: {
        workerAlias: "W-0123abcd", tabAlias: "T-0123abcd-2", documentAlias: "D-0123abcd-7",
        connectionAlias: "C-0123abcd-4", registrationAlias: "R-0123abcd-9",
    }});
    const [port] = f.ports;
    port.decide(1);

    const snapshot = f.diagnostics();
    assert.deepEqual(snapshot, {
        identity: {workerAlias: "W-0123abcd", tabAlias: "T-0123abcd-2", documentAlias: "D-0123abcd-7",
            connectionAlias: "C-0123abcd-4", registrationAlias: "R-0123abcd-9"},
        registered: true,
        acceptedDecision: {revision: 1, inputRevision: 1, enabled: true},
        localReport: {inputRevision: 1, nativeDark: "light", systemDark: true},
        marker: {occurrences: 1, foreground: "rgb(224, 244, 255)", background: "rgb(24, 26, 27)"},
    });
    const exported = JSON.stringify(snapshot);
    for (const raw of [port.connection, port.instance, port.rows[0].registration]) {
        assert.equal(exported.includes(raw), false);
    }
    const accepted = f.traces().findLast(row => row.event === "content-decision");
    assert.deepEqual([accepted.fields.workerAlias, accepted.fields.tabAlias, accepted.fields.documentAlias,
        accepted.fields.connectionAlias, accepted.fields.registrationAlias, accepted.fields.inputRevision],
        ["W-0123abcd", "T-0123abcd-2", "D-0123abcd-7", "C-0123abcd-4", "R-0123abcd-9", 1]);
});

test("missing diagnostic aliases do not gate a registered marker decision", async () => {
    const f = await readyFixture(lab, {diagnostics: null});
    const [port] = f.ports;
    port.decide(1);

    assert.equal(f.diagnostics().registered, true);
    assert.equal(f.diagnostics().identity, null);
    assert.equal(f.constructed.length, 1);
});

test("a disabled decision without a valid input revision removes the marker without advancing acceptance", async () => {
    const f = await readyFixture(), [port] = f.ports;
    port.decide(1);
    const [initial] = f.constructed;
    assert.ok(f.doc.adoptedStyleSheets.includes(initial));

    port.decide(2, false, {inputRevision: undefined});
    assert.ok(!f.doc.adoptedStyleSheets.includes(initial));
    assert.deepEqual(f.traces().filter(row => row.event === "content-decision").map(row => row.fields.revision), [1]);
    assert.equal(f.traces().findLast(row => row.event === "decision-rejected")?.fields.reason, "input-revision");

    port.decide(2, true);
    assert.equal(f.diagnostics().acceptedDecision.revision, 2);
    assert.equal(f.diagnostics().acceptedDecision.inputRevision, 1);
    assert.equal(f.doc.adoptedStyleSheets.length, 3);
});
