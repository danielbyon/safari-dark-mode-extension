import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import test from "node:test";

const cssomModule = await import("../src/cssom-notifications.ts").catch(() => undefined);
const observeCSSOM = cssomModule?.observeCSSOM;

function cssomFixture() {
    const rendererNode = {};
    class StyleSheet {
        constructor() {
            this._disabled = false;
        }
        get disabled() {
            return this._disabled;
        }
        set disabled(value) {
            this._disabled = Boolean(value);
        }
    }
    class CSSStyleSheet extends StyleSheet {
        constructor(ownerNode) {
            super();
            this.ownerNode = ownerNode;
            this.cssRules = [];
        }
        insertRule(rule, index = 0) {
            this.cssRules.splice(index, 0, rule);
            return index;
        }
        deleteRule(index) {
            this.cssRules.splice(index, 1);
        }
        replaceSync(text) {
            this.cssRules = [text];
        }
        replace(text) {
            let replacement;
            if (this.rejectionReason) {
                replacement = Promise.reject(this.rejectionReason);
            } else if (this.deferReplacement) {
                replacement = new Promise((resolve) => {
                    this.completeReplacement = () => {
                        this.cssRules = [text];
                        resolve(this);
                    };
                });
            } else {
                replacement = Promise.resolve().then(() => {
                    this.cssRules = [text];
                    return this;
                });
            }
            this.lastNativeReplacement = replacement;
            return replacement;
        }
    }
    class CSSGroupingRule {
        constructor(parentStyleSheet) {
            this.parentStyleSheet = parentStyleSheet;
            this.cssRules = [];
        }
        insertRule(rule, index = 0) {
            this.cssRules.splice(index, 0, rule);
            return index;
        }
        deleteRule(index) {
            this.cssRules.splice(index, 1);
        }
    }
    class CSSStyleDeclaration {
        constructor(parentRule) {
            this.parentRule = parentRule;
            this.values = new Map();
        }
        setProperty(name, value) {
            this.values.set(name, value);
        }
        removeProperty(name) {
            const value = this.values.get(name) ?? "";
            this.values.delete(name);
            return value;
        }
        get cssText() {
            return this.values.get("cssText") ?? "";
        }
        set cssText(value) {
            this.values.set("cssText", value);
        }
        get color() {
            return this.values.get("color") ?? "";
        }
        set color(value) {
            this.values.set("color", value);
        }
    }
    class CSSStyleRule {
        constructor(parentStyleSheet) {
            this.parentStyleSheet = parentStyleSheet;
            this.value = "";
        }
        get selectorText() {
            return this.value;
        }
        set selectorText(value) {
            this.value = value;
        }
    }
    const websiteSheet = new CSSStyleSheet({});
    const rendererSheet = new CSSStyleSheet(rendererNode);
    const adoptedSheet = new CSSStyleSheet(null);
    class Document {
        constructor() {
            this.defaultView = view;
            this.styleSheets = [websiteSheet, rendererSheet];
            this.currentAdoptedStyleSheets = [adoptedSheet];
        }
        get adoptedStyleSheets() {
            return this.currentAdoptedStyleSheets;
        }
        set adoptedStyleSheets(sheets) {
            this.currentAdoptedStyleSheets = [...sheets];
        }
    }
    const view = { CSSStyleSheet, CSSGroupingRule, CSSStyleDeclaration, CSSStyleRule, Document };
    const document = new Document();
    return { document, websiteSheet, rendererSheet, adoptedSheet, CSSStyleSheet, CSSGroupingRule, CSSStyleDeclaration, CSSStyleRule, rendererNode };
}

test("CSSOM notices cover ordinary, adopted, nested, deletion-only, and async changes", async () => {
    assert.equal(typeof observeCSSOM, "function", "the CSSOM observer is exported");
    if (!observeCSSOM) return;

    const fixture = cssomFixture();
    const { document, websiteSheet, rendererSheet, adoptedSheet, CSSStyleSheet, CSSGroupingRule, CSSStyleDeclaration, CSSStyleRule, rendererNode } = fixture;
    const originalInsert = CSSStyleSheet.prototype.insertRule;
    const originalDelete = CSSStyleSheet.prototype.deleteRule;
    const originalReplace = CSSStyleSheet.prototype.replace;
    const stylesheetPrototype = Object.getPrototypeOf(CSSStyleSheet.prototype);
    const originalDisabledSetter = Object.getOwnPropertyDescriptor(stylesheetPrototype, "disabled").set;
    const originalAdoption = Object.getOwnPropertyDescriptor(document.defaultView.Document.prototype, "adoptedStyleSheets").set;
    let notices = 0;
    websiteSheet.disabled = true;
    const stop = observeCSSOM(document, () => notices++, (node) => node === rendererNode);

    websiteSheet.insertRule("body { color: black }");
    websiteSheet.deleteRule(0);
    assert.equal(notices, 2);

    const group = new CSSGroupingRule(websiteSheet);
    group.insertRule("@supports (display: grid) {}");
    group.deleteRule(0);
    assert.equal(notices, 4);

    const declaration = new CSSStyleDeclaration({ parentStyleSheet: websiteSheet });
    declaration.setProperty("color", "black");
    declaration.removeProperty("color");
    assert.equal(notices, 6);
    declaration.cssText = "color: white";
    declaration.color = "white";
    new CSSStyleRule(websiteSheet).selectorText = "body.dark";
    assert.equal(notices, 9);

    adoptedSheet.insertRule("html { color-scheme: dark }");
    rendererSheet.insertRule("html { color-scheme: dark }");
    assert.equal(notices, 10);

    websiteSheet.replaceSync("body { background: white }");
    assert.equal(notices, 11);
    const replacement = websiteSheet.replace("body { background: black }");
    assert.notEqual(replacement, websiteSheet.lastNativeReplacement);
    assert.equal(await replacement, websiteSheet);
    assert.equal(notices, 12);
    assert.equal(websiteSheet.disabled, true);
    assert.deepEqual(websiteSheet.cssRules, ["body { background: black }"]);

    const noticesBeforeDisabledChanges = notices;
    websiteSheet.disabled = false;
    assert.equal(websiteSheet.disabled, false);
    assert.equal(notices, noticesBeforeDisabledChanges + 1);
    websiteSheet.disabled = true;
    assert.equal(websiteSheet.disabled, true);
    assert.equal(notices, noticesBeforeDisabledChanges + 2);

    stop();
    assert.equal(CSSStyleSheet.prototype.insertRule, originalInsert);
    assert.equal(CSSStyleSheet.prototype.deleteRule, originalDelete);
    assert.equal(CSSStyleSheet.prototype.replace, originalReplace);
    assert.equal(Object.getOwnPropertyDescriptor(stylesheetPrototype, "disabled").set, originalDisabledSetter);
    assert.equal(Object.getOwnPropertyDescriptor(document.defaultView.Document.prototype, "adoptedStyleSheets").set, originalAdoption);
});

test("adopted renderer sheets are excluded by positive stylesheet identity", () => {
    assert.equal(typeof observeCSSOM, "function", "the CSSOM observer is exported");
    if (!observeCSSOM) return;

    const fixture = cssomFixture();
    const rendererAdoptedSheet = new fixture.CSSStyleSheet(null);
    fixture.document.adoptedStyleSheets.push(rendererAdoptedSheet);
    let notices = 0;
    const stop = observeCSSOM(
        fixture.document,
        () => notices++,
        (node) => node === fixture.rendererNode,
        (sheet) => sheet === rendererAdoptedSheet,
    );
    rendererAdoptedSheet.insertRule("html { color-scheme: dark }");
    fixture.adoptedSheet.insertRule("body { color: black }");
    assert.equal(notices, 1);
    stop();
});

test("adopting an existing website sheet requests reevaluation and filters renderer sheets", async () => {
    assert.equal(typeof observeCSSOM, "function", "the CSSOM observer is exported");
    if (!observeCSSOM) return;

    const fixture = cssomFixture();
    const rendererAdoptedSheet = new fixture.CSSStyleSheet(null);
    const websiteAdoptedSheet = new fixture.CSSStyleSheet(null);
    let notices = 0;
    const stop = observeCSSOM(
        fixture.document,
        () => notices++,
        (node) => node === fixture.rendererNode,
        (sheet) => sheet === rendererAdoptedSheet,
    );
    fixture.document.adoptedStyleSheets = [...fixture.document.adoptedStyleSheets, rendererAdoptedSheet];
    await Promise.resolve();
    assert.equal(notices, 0);
    fixture.document.adoptedStyleSheets = [...fixture.document.adoptedStyleSheets, websiteAdoptedSheet];
    await Promise.resolve();
    assert.equal(notices, 1);
    stop();
});

test("a pending replacement cannot notify a successor after its observer retires", async () => {
    assert.equal(typeof observeCSSOM, "function", "the CSSOM observer is exported");
    if (!observeCSSOM) return;

    const fixture = cssomFixture();
    fixture.websiteSheet.deferReplacement = true;
    let obsoleteNotices = 0;
    let currentNotices = 0;
    const stopObsolete = observeCSSOM(fixture.document, () => obsoleteNotices++);
    const replacement = fixture.websiteSheet.replace("body { color: white }");
    assert.notEqual(replacement, fixture.websiteSheet.lastNativeReplacement);
    stopObsolete();
    const stopCurrent = observeCSSOM(fixture.document, () => currentNotices++);
    fixture.websiteSheet.completeReplacement();
    await replacement;
    await Promise.resolve();
    assert.equal(obsoleteNotices, 0);
    assert.equal(currentNotices, 0);
    stopCurrent();
});

test("a rejected replacement preserves its rejection reason and does not notify", async () => {
    assert.equal(typeof observeCSSOM, "function", "the CSSOM observer is exported");
    if (!observeCSSOM) return;

    const fixture = cssomFixture();
    const reason = new Error("website replacement rejected");
    fixture.websiteSheet.rejectionReason = reason;
    let notices = 0;
    const stop = observeCSSOM(fixture.document, () => notices++);
    const replacement = fixture.websiteSheet.replace("body { color: black }");
    assert.notEqual(replacement, fixture.websiteSheet.lastNativeReplacement);
    await assert.rejects(replacement, (error) => error === reason);
    assert.equal(notices, 0);
    stop();
});

test("a notification failure does not reject a successful replacement", async () => {
    assert.equal(typeof observeCSSOM, "function", "the CSSOM observer is exported");
    if (!observeCSSOM) return;

    const fixture = cssomFixture();
    const stop = observeCSSOM(fixture.document, () => {
        throw new Error("renderer refresh failed");
    });
    const replacement = fixture.websiteSheet.replace("body { color: black }");
    assert.equal(await replacement, fixture.websiteSheet);
    stop();
});

test("an unhandled replacement rejection remains observable", () => {
    const moduleURL = new URL("../src/cssom-notifications.ts", import.meta.url).href;
    const source = `
        const { observeCSSOM } = await import(${JSON.stringify(moduleURL)});
        class CSSStyleSheet {
            replace() { return Promise.reject(new Error("expected rejection")); }
        }
        const sheet = new CSSStyleSheet();
        const document = {
            defaultView: { CSSStyleSheet },
            styleSheets: [sheet],
            adoptedStyleSheets: [],
        };
        const stop = observeCSSOM(document, () => {});
        process.on("unhandledRejection", (reason) => {
            if (reason?.message === "expected rejection") {
                process.stdout.write("UNHANDLED_REJECTION_PRESERVED");
                stop();
            } else {
                process.exitCode = 2;
            }
        });
        sheet.replace();
    `;
    const result = spawnSync(process.execPath, ["--input-type=module", "-e", source], {
        encoding: "utf8",
        timeout: 5_000,
    });
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /UNHANDLED_REJECTION_PRESERVED/);
});
