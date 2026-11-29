import { documentPortFixture } from "../scripts/document-port-fixture.mjs";
import assert from "node:assert/strict";
import test from "node:test";

async function mountContent(t, name) {
    const messages = [];
    const styles = new Set();
    const worker = documentPortFixture(message => messages.push(message));
    let scheme = "light";
    let onSystemChange;
    let onMutation;
    const media = {matches:true, addListener(fn) { onSystemChange = fn; }};
    const win = new EventTarget();
    win.top = win;
    const sheet = {media:{mediaText:""}, cssRules:[{type:1, selectorText:":root",
        style:{getPropertyValue:() => scheme}}]};
    const doc = Object.assign(new EventTarget(), {
        readyState:"complete", styleSheets:[sheet], querySelectorAll:() => [], querySelector:() => null,
        head:{append:node => styles.add(node)}, createElement() {
            const node = {remove:() => styles.delete(node), style:{}};
            return node;
        },
    });
    const runtime = {connect: worker.connect, sendMessage: worker.register};
    const globals = {browser:{runtime}, window:win, document:doc, location:new URL("http://127.0.0.1:8787/page.html"),
        matchMedia:() => media, MutationObserver:class {
            constructor(fn) { onMutation = fn; }
            observe() {} takeRecords() { return []; }
        }};
    Object.assign(globalThis, globals);
    t.mock.method(globalThis, "setInterval", () => 0);
    t.after(() => {
        for (const key of [...Object.keys(globals), "safariProbeObservations"]) delete globalThis[key];
    });
    await import(`../extension/content.ts?input=${name}`);
    await worker.settle();
    const report = () => messages.findLast(m => m.type === "report");
    const prior = report();
    const enabled = {type:"decision", renderer:"marker", reason:"active", enabled:true, privileged:false,
        fix:true, instance:"test", inputRevision:prior.inputRevision, revision:1,
        appearance:{mode:"adaptive", theme:"graphite", brightness:100, linkColor:"#123456"}};
    return {messages, styles, doc, deliver: worker.deliver, report, enabled,
        darken() { scheme = "dark"; onMutation([]); },
        changeSystem() { media.matches = false; onSystemChange(); }};
}

for (const input of ["native-dark", "system"]) {
    test(`a queued decision cannot undo local ${input} invalidation before the new decision arrives`, async t => {
        const {messages, styles, deliver, report, enabled, darken, changeSystem} = await mountContent(t, input);
        const prior = report();
        deliver(enabled);
        assert.equal(styles.size, 1);
        if (input === "native-dark") darken();
        else changeSystem();
        const current = report();
        assert.equal(styles.size, 0);
        assert.equal(current.nativeDark, input === "native-dark" ? "dark" : "light");
        assert.equal(current.systemDark, input === "native-dark");
        const applied = () => messages.filter(m => m.event === "marker-inserted").length;
        deliver({...enabled, revision:2});
        assert.equal(styles.size, 0, "an obsolete enable must never reinsert the marker");
        assert.equal(applied(), 1, "no intervening marker application");
        assert.ok(current.inputRevision > prior.inputRevision);
        deliver({...enabled, revision:3, inputRevision:current.inputRevision, enabled:false, fix:false, reason:input});
        assert.equal(styles.size, 0);
        // The current background decision can permit an explicit preview or a saved On rule.
        deliver({...enabled, revision:4, inputRevision:current.inputRevision, reason:input === "native-dark" ? "preview" : "active"});
        assert.equal(styles.size, 1);
    });
}

test("input invalidation during marker append tears it down before an authorized recovery", async t => {
    const {doc, styles, deliver, report, enabled, darken} = await mountContent(t, "reentrant");
    const append = doc.head.append;
    doc.head.append = node => {
        append(node);
        doc.head.append = append;
        darken();
    };

    deliver(enabled);
    assert.equal(report().nativeDark, "dark");
    assert.ok(report().inputRevision > enabled.inputRevision);
    assert.equal(styles.size, 0, "the invalidated append left a marker attached");

    deliver({...enabled, revision: 2, inputRevision: report().inputRevision, reason: "preview"});
    assert.equal(styles.size, 1, "the current preview can apply after teardown");
    deliver({...enabled, revision: 3, enabled: false});
    assert.equal(styles.size, 0, "the recovered marker is still owned and removable");
});
