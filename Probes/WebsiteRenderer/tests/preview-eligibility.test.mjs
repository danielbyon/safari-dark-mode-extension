import assert from "node:assert/strict";
import test from "node:test";
import {URLSearchParams} from "node:url";
import {loadClassicScript} from "./helpers.mjs";

async function runPreviewFixture(search) {
    const status = {textContent: ""};
    const calls = [];
    const renderer = {
        enabled: false,
        enable(appearance, fixes) {
            calls.push({appearance, fixes});
            this.enabled = true;
        },
        isEnabled() {
            return this.enabled;
        },
    };
    let listener;
    const globals = {
        DarkReader: renderer,
        URLSearchParams,
        document: {
            getElementById(id) {
                return id === "preview-result" ? status : null;
            },
        },
        location: {search, pathname: "/preview-fixture.html"},
        browser: {runtime: {onMessage: {addListener(handler) { listener = handler; }}}},
    };
    const context = await loadClassicScript("scripts/message-bridge.js", globals);
    await loadClassicScript("scripts/preview-eligibility-fixture.js", context);
    return {
        calls,
        renderer,
        status,
        location: context.location,
        activate() {
            let response;
            listener({channel: "website-renderer-probe", action: "set-enabled", enabled: true}, {}, (value) => {
                response = value;
            });
            return response;
        },
    };
}

test("eligible explicit preview forwards the bundled fix while ordinary activation stays blocked", async () => {
    const fixture = await runPreviewFixture("?syntheticPreview=1&permission=granted&access=valid&pauseEverywhere=off&savedPreference=off&nativeDark=on");

    assert.equal(fixture.renderer.enabled, true);
    assert.equal(fixture.calls.length, 1);
    assert.deepEqual(JSON.parse(JSON.stringify(fixture.calls[0].appearance)), {
        brightness: 76,
        contrast: 84,
        sepia: 4,
        darkSchemeBackgroundColor: "#202533",
        darkSchemeTextColor: "#687080",
    });
    assert.deepEqual(JSON.parse(JSON.stringify(fixture.calls[0].fixes)), {invert: [".compatibility-fixture-mark"]});
    assert.equal(new URLSearchParams(fixture.location.search).get("savedPreference"), "off");
    const ordinaryResult = fixture.activate();
    assert.equal(ordinaryResult.ok, false);
    assert.equal(fixture.calls.length, 1);
    assert.equal(fixture.renderer.enabled, true);
    assert.equal(fixture.status.textContent, "Synthetic preview enabled with its bundled compatibility fix.");
});

for (const [name, search] of [
    ["permission denial", "?syntheticPreview=1&permission=denied&access=valid&pauseEverywhere=off"],
    ["invalid access", "?syntheticPreview=1&permission=granted&access=invalid&pauseEverywhere=off"],
    ["Pause Everywhere", "?syntheticPreview=1&permission=granted&access=valid&pauseEverywhere=on"],
]) {
    test(`${name} independently blocks the synthetic preview`, async () => {
        const fixture = await runPreviewFixture(search);

        assert.equal(fixture.calls.length, 0);
        assert.equal(fixture.renderer.enabled, false);
        assert.equal(fixture.status.textContent, "Synthetic preview blocked by an eligibility gate.");
        assert.equal(fixture.activate().ok, false);
        assert.equal(fixture.calls.length, 0);
        assert.equal(fixture.renderer.enabled, false);
    });
}

test("does not run when no explicit preview was requested", async () => {
    const fixture = await runPreviewFixture("?permission=granted&access=valid&pauseEverywhere=off");

    assert.equal(fixture.calls.length, 0);
    assert.equal(fixture.renderer.enabled, false);
    assert.equal(fixture.status.textContent, "Synthetic preview was not requested.");
});

for (const [name, settings] of [
    ["saved Off", "savedPreference=off&nativeDark=off"],
    ["native dark", "savedPreference=on&nativeDark=on"],
]) {
    test(`ordinary popup activation respects ${name}`, async () => {
        const fixture = await runPreviewFixture(`?permission=granted&access=valid&pauseEverywhere=off&${settings}`);
        assert.equal(fixture.activate().ok, false);
        assert.equal(fixture.renderer.enabled, false);
        assert.equal(fixture.calls.length, 0);
    });
}

test("eligible ordinary popup activation leaves preview-specific appearance alone", async () => {
    const fixture = await runPreviewFixture("?permission=granted&access=valid&pauseEverywhere=off&savedPreference=on&nativeDark=off");
    assert.equal(fixture.activate().ok, true);
    assert.equal(fixture.renderer.enabled, true);
    assert.equal(fixture.calls.length, 1);
    assert.equal(fixture.calls[0].appearance.brightness, 100);
    assert.equal(fixture.calls[0].fixes, undefined);
});
