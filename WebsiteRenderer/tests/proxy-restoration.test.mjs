import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import test from "node:test";
import vm from "node:vm";
import {readAdaptedRenderer} from "../scripts/adapted-renderer.mjs";

const bundle = process.env.RENDERER_UNDER_TEST
    ? await readFile(process.env.RENDERER_UNDER_TEST, "utf8")
    : (await readAdaptedRenderer({proxyRestoration: true})).toString("utf8");
const functionStart = bundle.indexOf("function injectProxy(");
const end = bundle.indexOf("\n    }", functionStart);
assert.ok(functionStart >= 0 && end > functionStart);
const proxy = bundle.slice(functionStart, end + "\n    }".length);

function page() {
    const scope = vm.createContext({
        EventTarget: globalThis.EventTarget,
        CustomEvent: globalThis.CustomEvent,
    });
    vm.runInContext(proxy + `
        const document = new EventTarget();
        class Element extends EventTarget {
            attachShadow(options) { return {host: this, options}; }
        }
        class CSSStyleSheet {
            cssRules = [];
            addRule() { return -1; }
            insertRule(rule, index = 0) {
                if (!(this instanceof CSSStyleSheet)) throw new TypeError("invalid receiver");
                if (!rule) throw new SyntaxError("missing rule");
                return index;
            }
            replace() { return this.pending; }
        }
        class CSSGroupingRule {
            insertRule(rule, index = 0) {
                if (!(this instanceof CSSGroupingRule)) throw new TypeError("invalid receiver");
                if (!rule) throw new SyntaxError("missing rule");
                return index;
            }
            deleteRule(index) {
                if (!(this instanceof CSSGroupingRule)) throw new TypeError("invalid receiver");
                if (typeof index !== "number") throw new TypeError("invalid index");
            }
        }
        class Document {
            get styleSheets() { return this.sheetList; }
            get adoptedStyleSheets() { return this.sheets; }
            set adoptedStyleSheets(sheets) { this.sheets = sheets; }
        }
        class StyleSheetList extends Array {
            item(index) {
                if (this !== doc.sheetList) throw new TypeError("invalid list receiver");
                return this[index] ?? null;
            }
        }
        class ShadowRoot extends Document {}
        class CustomElementRegistry {
            define() {}
        }
        class CSSStyleDeclaration {
            setProperty() {}
            removeProperty() { return "old"; }
        }
        const location = {hostname: "localhost"};
        const window = {};
        const owner = new Element();
        const sheet = new CSSStyleSheet();
        sheet.ownerNode = owner;
        const doc = new Document();
        doc.isConnected = true;
        doc.sheetList = new StyleSheetList(sheet);
        doc.dispatchEvent = document.dispatchEvent.bind(document);
        doc.sheets = [];
        const nativeInsert = CSSStyleSheet.prototype.insertRule;
        const nativeAdopted = Object.getOwnPropertyDescriptor(Document.prototype, "adoptedStyleSheets");
        function disable() { document.dispatchEvent(new CustomEvent("__darkreader__cleanUp")); }
    `, scope);
    return (source) => vm.runInContext(source, scope);
}

test("proxy restores owned descriptors through repeated cycles without duplicate events", () => {
    const run = page();
    assert.equal(run(`
        let changes = 0;
        owner.addEventListener("__darkreader__updateSheet", () => changes++);
        for (let i = 0; i < 3; i++) {
            disable();
            injectProxy(true, true);
            if (sheet.insertRule("p{}", i) !== i) throw new Error("wrong return");
            disable();
            if (CSSStyleSheet.prototype.insertRule !== nativeInsert) throw new Error("method not restored");
            const restored = Object.getOwnPropertyDescriptor(Document.prototype, "adoptedStyleSheets");
            if (restored.get !== nativeAdopted.get || restored.set !== nativeAdopted.set) throw new Error("accessor not restored");
        }
        changes;
    `), 3);
});

test("proxy preserves later methods, accessors, descriptor flags and deletions", () => {
    const run = page();
    assert.equal(run(`
        injectProxy(true, true);
        const websiteInsert = () => 17;
        const websiteGetter = () => [];
        CSSStyleSheet.prototype.insertRule = websiteInsert;
        Object.defineProperty(Document.prototype, "styleSheets", {get: websiteGetter});
        Object.defineProperty(Document.prototype, "adoptedStyleSheets", {enumerable: true});
        const changed = Object.getOwnPropertyDescriptor(Document.prototype, "adoptedStyleSheets");
        delete Element.prototype.attachShadow;
        disable();
        const after = Object.getOwnPropertyDescriptor(Document.prototype, "adoptedStyleSheets");
        CSSStyleSheet.prototype.insertRule === websiteInsert &&
            Object.getOwnPropertyDescriptor(Document.prototype, "styleSheets").get === websiteGetter &&
            after.enumerable && after.get === changed.get && after.set === changed.set &&
            !Object.hasOwn(Element.prototype, "attachShadow");
    `), true);
});

test("retired methods and accessors delegate without notifications", () => {
    const run = page();
    assert.equal(run(`
        let changes = 0;
        owner.addEventListener("__darkreader__updateSheet", () => changes++);
        injectProxy(true, true);
        const wrapper = CSSStyleSheet.prototype.insertRule;
        const getter = Object.getOwnPropertyDescriptor(Document.prototype, "adoptedStyleSheets").get;
        const site = function (...args) { return wrapper.apply(this, args); };
        CSSStyleSheet.prototype.insertRule = site;
        disable();
        const value = wrapper.call(sheet, "p{}", 8);
        let invalidReceiver = false, nativeError = false;
        try { wrapper.call({}, "p{}"); } catch (error) { invalidReceiver = error instanceof TypeError; }
        try { wrapper.call(sheet, ""); } catch (error) { nativeError = error instanceof SyntaxError; }
        const rawArray = getter.call(doc) === doc.sheets;
        injectProxy(true, true);
        sheet.insertRule("p{}");
        disable();
        value === 8 && invalidReceiver && nativeError && rawArray && changes === 1 &&
            CSSStyleSheet.prototype.insertRule === site;
    `), true);
});

test("nested CSS rule mutations report changes to their parent stylesheet", () => {
    const run = page();
    assert.equal(run(`
        let ordinaryChanges = 0;
        let adoptedChanges = 0;
        let forcedOrdinaryChanges = 0;
        owner.addEventListener("__darkreader__updateSheet", (event) => {
            ordinaryChanges++;
            if (event.detail?.forceRebuild) forcedOrdinaryChanges++;
        });
        document.addEventListener("__darkreader__adoptedStyleSheetChange", () => adoptedChanges++);
        injectProxy(true, true);
        const retained = doc.adoptedStyleSheets;
        retained.push(sheet);
        const nested = new CSSGroupingRule();
        nested.parentStyleSheet = sheet;
        const insertionIndex = nested.insertRule("p{}", 3);
        nested.deleteRule(insertionIndex);
        let nativeError = false;
        try { nested.insertRule(""); } catch (error) { nativeError = error instanceof SyntaxError; }
        insertionIndex === 3 && nativeError && ordinaryChanges === 2 &&
            forcedOrdinaryChanges === 1 && adoptedChanges === 2;
    `), true);
});

test("retained stylesheet lists keep native receiver semantics after disable", () => {
    const run = page();
    assert.equal(run(`
        injectProxy(true, true);
        const retainedList = doc.styleSheets;
        disable();
        retainedList.item(0) === sheet && retainedList.item(1) === null && retainedList[0] === sheet;
    `), true);
});

test("partial install and individual cleanup errors retire all wrappers", () => {
    const run = page();
    assert.equal(run(`
        const nativeDefine = Object.defineProperty;
        let wrapper;
        let changes = 0;
        owner.addEventListener("__darkreader__updateSheet", () => changes++);
        Object.defineProperty = (object, key, descriptor) => {
            if (object === Element.prototype && key === "attachShadow") {
                wrapper = CSSStyleSheet.prototype.insertRule;
                throw new Error("install failed");
            }
            return nativeDefine(object, key, descriptor);
        };
        try { injectProxy(true, true); } catch {}
        Object.defineProperty = nativeDefine;
        const rolledBack = CSSStyleSheet.prototype.insertRule === nativeInsert;
        const nativeShadow = Element.prototype.attachShadow;
        injectProxy(true, true);
        Object.defineProperty = (object, key, descriptor) => {
            if (object === Document.prototype && key === "styleSheets") throw new Error("restore failed");
            return nativeDefine(object, key, descriptor);
        };
        disable();
        Object.defineProperty = nativeDefine;
        wrapper.call(sheet, "p{}") === 0 && rolledBack && changes === 0 &&
            CSSStyleSheet.prototype.insertRule === nativeInsert && Element.prototype.attachShadow === nativeShadow;
    `), true);
});

test("pending notifications and retained arrays stay quiet after teardown", async () => {
    const run = page();
    assert.equal(await run(`
        (async () => {
            let changes = 0;
            owner.addEventListener("__darkreader__updateSheet", () => changes++);
            document.addEventListener("__darkreader__adoptedStyleSheetsChange", () => changes++);
            injectProxy(true, true);
            const adopted = doc.adoptedStyleSheets;
            let finish;
            sheet.pending = new Promise((resolve) => { finish = resolve; });
            const returned = sheet.replace("p{}");
            disable();
            finish(sheet);
            adopted.push(new CSSStyleSheet());
            const resolved = await returned;
            return resolved === sheet && returned === sheet.pending && doc.sheets.length === 1 && changes === 0;
        })();
    `), true);
});

test("a retained adopted stylesheet list stays identical and observed after reactivation", async () => {
    const run = page();
    assert.equal(await run(`
        (async () => {
            let changes = 0;
            document.addEventListener("__darkreader__adoptedStyleSheetsChange", () => changes++);
            injectProxy(true, true);
            const retained = doc.adoptedStyleSheets;
            disable();
            retained.push(new CSSStyleSheet());
            const remainedQuietWhileDisabled = changes === 0;
            injectProxy(true, true);
            const current = doc.adoptedStyleSheets;
            const sameReference = current === retained;
            const beforeWrite = changes;
            retained.push(new CSSStyleSheet());
            return [remainedQuietWhileDisabled, sameReference, changes > beforeWrite, retained.length === 2].join(",");
        })();
    `), "true,true,true,true");
});

test("replace returns the native promise and leaves its rejection observable", async () => {
    const run = page();
    assert.equal(await run(`
        (async () => {
            const nativeReplace = CSSStyleSheet.prototype.replace;
            injectProxy(true, true);
            const failure = new Error("site replacement failed");
            const nativePromise = Promise.reject(failure);
            sheet.pending = nativePromise;
            const returned = sheet.replace("p{}");
            disable();
            let observed;
            try {
                await returned;
            } catch (error) {
                observed = error;
            }
            return CSSStyleSheet.prototype.replace === nativeReplace &&
                returned === nativePromise && observed === failure;
        })();
    `), true);
});

test("a retired blob check releases its waiters and the next proxy can check again", async () => {
    const begin = bundle.indexOf("    let isBlobURLSupported");
    const finish = bundle.indexOf("    function onCSPError", begin);
    assert.ok(begin >= 0 && finish > begin);
    const run = page();
    const state = await run(bundle.slice(begin, finish) + `
        (async () => {
            let requests = 0;
            let results = 0;
            document.addEventListener("__darkreader__blobURLCheckRequest", () => requests++);
            document.dispatchEvent(new CustomEvent("__darkreader__inlineScriptsAllowed"));
            requestBlobURLCheck().then(() => results++);
            requestBlobURLCheck().then(() => results++);
            disable();
            for (let i = 0; i < 5; i++) await Promise.resolve();
            if (results !== 2 || requests !== 1) return "old waiters did not settle";
            document.dispatchEvent(new CustomEvent("__darkreader__inlineScriptsAllowed"));
            const current = requestBlobURLCheck();
            if (requests !== 2) return "no new request";
            document.dispatchEvent(new CustomEvent("__darkreader__blobURLCheckResponse", {detail: {blobURLAllowed: false}}));
            await current;
            return isBlobURLCheckResultReady() && isBlobURLSupported === false ? "settled" : "no result";
        })();
    `);
    assert.equal(state, "settled");
});

test("reentrant teardown stops notifying other adopted stylesheet owners", () => {
    for (const mutate of ["sheet.insertRule('p{}')", "declaration.setProperty('color', 'red')"]) {
        const run = page();
        assert.equal(run(`
            injectProxy(true, true);
            const second = new Document();
            second.isConnected = true;
            second.dispatchEvent = () => {};

            let receivedAfterDisable = 0;
            const declaration = new CSSStyleDeclaration();
            sheet.cssRules = [{style: declaration}];
            doc.adoptedStyleSheets = [sheet];
            second.adoptedStyleSheets = [sheet];
            doc.dispatchEvent = () => disable();
            second.dispatchEvent = () => receivedAfterDisable++;
            ${mutate};
            receivedAfterDisable;
        `), 0);
    }
});
