import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";
import { runInNewContext } from "node:vm";
import { captureNativeDark } from "../extension/native-dark.ts";
import { createFixtureHandler } from "../fixtures/server.mjs";

const origins = {
  top: "http://127.0.0.1:56712", frame: "http://localhost:56712",
  resource: "http://127.0.0.1:56713", denied: "http://localhost:56713",
};
const serve = createFixtureHandler(origins);
function get(url) {
  const response = { headers: {} };
  serve({ url, method: "GET", headers: { host: new URL(origins.top).host } }, {
    setHeader(name, value) { response.headers[name] = value; },
    writeHead(status, headers) { assert.equal(status, 200); Object.assign(response.headers, headers); },
    end(body) { response.body = body; },
  });
  return response;
}

test("both marker arms serve identical assets and preserve the historical ordinary and strict responses", () => {
  const page = "/page.html?theme=light";
  const legacy = get(page);
  const strict = get(`${page}&csp=strict`);
  assert.equal(legacy.body, strict.body);
  assert.equal(legacy.headers["Content-Security-Policy"], undefined);
  const sha = body => createHash("sha256").update(body).digest("hex");
  // These are the lab-port receipts for the original inline-marker runs.
  assert.equal(sha(legacy.body), "409f6248698844c6acda0edb913aafec6c0352f9868a86a2d1b9f45ca20f33a3");
  assert.equal(sha(get("/page.js").body), "9d9c66d20402ffee4ac2c8e241a34aa9f98cccf3255a930942873ec6732500a3");
  assert.equal(sha(get("/site.css").body), "27d043444134e088490cdaf84e57b3fdfd1c200c53b7c0e2bdc9af4c6bd6442c");
  assert.equal(sha(strict.headers["Content-Security-Policy"]), "5704f85f392cc79e7391ab258224b353721c8eaca4345a6b6c431420ccb283c4");

  const route = `${page}&inventory=1`;
  const html = get(route).body;
  assert.doesNotMatch(legacy.body, /marker-inventory/);
  assert.match(html, /href="\/theme-a.css"/);
  assert.match(html, /<script src="\/marker-inventory.js"><\/script>/);
  assert.equal(get("/marker-inventory.js").headers["Content-Type"], "text/javascript");
  for (const arm of ["", "&marker=inline"]) {
    const ordinary = get(`${route}${arm}`);
    const restricted = get(`${route}${arm}&csp=strict`);
    assert.equal(ordinary.body, html);
    assert.equal(restricted.body, html);
    assert.deepEqual(ordinary.headers, legacy.headers);
    assert.deepEqual(restricted.headers, strict.headers);
  }
});

class Sheet {
  replaceSync(css) { this.css = css; }
}

// The VM supplies computed values. Safari's cascade and CSP need separate measurements.
function fixture(search = "", SheetConstructor = Sheet) {
  const nodes = {
    sample: new EventTarget(), reorder: new EventTarget(), dark: new EventTarget(),
    "site-swatch": {}, "sheet-a": { media: "all" },
  };
  const records = [];
  nodes.samples = { append(line) { records.push(JSON.parse(line)); } };
  const root = { color: "rgb(24, 35, 50)", backgroundColor: "rgb(250, 250, 250)", colorScheme: "light" };
  const swatch = { color: "rgb(38, 115, 77)", backgroundColor: "rgba(0, 0, 0, 0)" };
  const styleElements = [];
  const document = {
    documentElement: {}, adoptedStyleSheets: [],
    getElementById: id => nodes[id],
    querySelectorAll(selector) { assert.equal(selector, "style"); return styleElements; },
  };
  runInNewContext(get("/marker-inventory.js").body, {
    document, CSSStyleSheet: SheetConstructor, location: { search }, URLSearchParams, performance,
    getComputedStyle(node) {
      if (node === document.documentElement) return root;
      assert.equal(node, nodes["site-swatch"]);
      return swatch;
    },
  });
  function click(id) {
    nodes[id].dispatchEvent(new Event("click"));
    return records.at(-1);
  }
  return { document, records, root, swatch, styleElements, lightLink: nodes["sheet-a"], click };
}

test("constructed control preserves A, B and C by reference and reports both removals", () => {
  const { document, records, swatch, root, click } = fixture("?inventory=1&csp=strict");
  const [a, b] = document.adoptedStyleSheets;
  const marker = new Sheet();
  assert.equal(records[0].action, "ready");
  assert.equal(records[0].arm, "constructed");
  assert.equal(records[0].policy, "strict");
  assert.deepEqual(records[0].order, ["A", "B"]);
  assert.equal(records[0].adoptedCount, 2);
  assert.equal(records[0].markerCount, null);
  assert.equal(a.css, "#site-swatch { color: #184674 }");
  assert.equal(b.css, "#site-swatch { color: #26734d }");

  document.adoptedStyleSheets.push(marker);
  root.color = "rgb(224, 244, 255)";
  root.backgroundColor = "rgb(24, 26, 27)";
  const enabled = click("sample");
  assert.deepEqual(enabled.order, ["A", "B", "M"]);
  assert.deepEqual(enabled.root, { color: root.color, background: root.backgroundColor, scheme: "light" });
  const reordered = click("reorder");
  assert.deepEqual(reordered.order, ["B", "M", "C", "A"]);
  assert.equal(reordered.adoptedCount, 4);
  assert.equal(reordered.markerCount, 1);
  const [first, second, c, last] = document.adoptedStyleSheets;
  assert.equal(first, b);
  assert.equal(second, marker);
  assert.equal(last, a);
  assert.equal(c.css, "#site-swatch { background-color: #f5db91 }");

  swatch.color = "rgb(24, 70, 116)";
  swatch.backgroundColor = "rgb(245, 219, 145)";
  for (let removal = 0; removal < 2; removal++) {
    document.adoptedStyleSheets = document.adoptedStyleSheets.filter(sheet => sheet !== marker);
    const sample = click("sample");
    assert.deepEqual(sample.order, ["B", "C", "A"]);
    assert.equal(sample.markerCount, 0);
    assert.equal(sample.adoptedCount, 3);
    assert.deepEqual(sample.swatch, { color: swatch.color, background: swatch.backgroundColor });
  }
});

test("inline control reorders only the site sheets and observes the style element independently", () => {
  const f = fixture("?inventory=1&marker=inline");
  f.styleElements.push({});
  const active = f.click("sample");
  assert.equal(active.arm, "inline");
  assert.equal(active.styleElementCount, 1);
  assert.deepEqual(active.order, ["A", "B"]);
  assert.deepEqual(f.click("reorder").order, ["B", "C", "A"]);
  f.styleElements.pop();
  const paused = f.click("sample");
  assert.equal(paused.styleElementCount, 0);
  assert.equal(paused.markerCount, null);
  assert.deepEqual(paused.order, ["B", "C", "A"]);
});

test("ambiguous additions and a replacement marker stay visible without a fixture write", () => {
  const { document, click } = fixture();
  const list = document.adoptedStyleSheets;
  list.push(new Sheet(), new Sheet());
  assert.deepEqual(click("reorder").order, ["A", "B", "other", "other"]);
  assert.equal(document.adoptedStyleSheets, list);
  list.pop();
  assert.equal(click("sample").markerCount, 1);
  list.push(list[2]);
  assert.equal(click("sample").markerCount, 2);
  list.splice(2, 2, new Sheet());
  const replacement = click("reorder");
  assert.equal(replacement.action, "unexpected-order");
  assert.deepEqual(replacement.order, ["A", "B", "other"]);
  assert.equal(replacement.markerCount, 0);
  assert.equal(document.adoptedStyleSheets, list);
});

test("a failed site-sheet setup leaves appearance and inventory available", () => {
  const f = fixture("", class { replaceSync() { throw new TypeError(); } });
  assert.equal(f.records[0].setupError, "TypeError");
  assert.equal(f.records[0].root.color, f.root.color);
  assert.equal(f.click("reorder").action, "unexpected-order");
  assert.deepEqual(f.document.adoptedStyleSheets, []);
});

test("only a fresh inventory detects the new dark sheet while the marker is active", () => {
  // Model just the root declaration read by the probe's detector.
  class ThemeSheet extends Sheet {
    media = { mediaText: "" };
    get cssRules() {
      const scheme = this.css?.match(/^:root\s*\{\s*color-scheme:\s*(\w+)/)?.[1];
      return scheme ? [{ type: 1, selectorText: ":root", style: { getPropertyValue: () => scheme } }] : [];
    }
  }
  const { document, records, lightLink, click } = fixture("", ThemeSheet);
  const light = new ThemeSheet();
  light.replaceSync(get("/theme-a.css").body);
  light.media = { get mediaText() { return lightLink.media; } };
  const marker = new Sheet();
  const detect = () => captureNativeDark(
    [light, ...document.adoptedStyleSheets.filter(sheet => sheet !== marker)], media => media === "all",
  );
  document.adoptedStyleSheets.push(marker);
  click("reorder");
  const previous = [...document.adoptedStyleSheets];
  const before = detect();
  assert.equal(before().scheme, "light");
  const dark = click("dark");
  assert.equal(records.at(-2).action, "before-dark");
  assert.equal(records.at(-2).lightMedia, "all");
  assert.equal(dark.action, "dark-selected");
  assert.equal(dark.lightMedia, "not all");
  assert.deepEqual(dark.order, ["B", "M", "C", "A", "D"]);
  assert.equal(dark.markerCount, 1);
  for (const [index, sheet] of previous.entries()) assert.equal(document.adoptedStyleSheets[index], sheet);
  const newSheet = document.adoptedStyleSheets.at(-1);
  assert.equal(previous.includes(newSheet), false);
  assert.equal(newSheet.css, ":root { color-scheme: dark; color: #fafafa; background-color: #182332; }");
  assert.equal(before().scheme, "unknown");
  assert.deepEqual(detect()(), { scheme: "dark", reason: "root-declaration" });
  document.adoptedStyleSheets = document.adoptedStyleSheets.filter(sheet => sheet !== marker);
  assert.deepEqual(click("sample").order, ["B", "C", "A", "D"]);
});
