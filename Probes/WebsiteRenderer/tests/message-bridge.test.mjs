import assert from "node:assert/strict";
import test from "node:test";
import {loadClassicScript} from "./helpers.mjs";

const CHANNEL = "website-renderer-probe";

function sendMessage(listener, request) {
    let response;
    let responseCount = 0;
    const returnValue = listener(request, {id: "popup"}, (value) => {
        response = value;
        responseCount += 1;
    });
    return {returnValue, response, responseCount};
}

async function installBridge(renderer) {
    let listener;
    const browser = {
        runtime: {
            onMessage: {
                addListener(candidate) {
                    listener = candidate;
                },
            },
        },
    };
    const globals = {browser};
    if (renderer) {
        globals.DarkReader = renderer;
    }
    const context = await loadClassicScript("scripts/message-bridge.js", globals);
    return {browser, listener, context};
}

test("registers one content-script message listener", async () => {
    let registrations = 0;
    const browser = {
        runtime: {
            onMessage: {
                addListener() {
                    registrations += 1;
                },
            },
        },
    };

    await loadClassicScript("scripts/message-bridge.js", {browser});

    assert.equal(registrations, 1);
});

test("reports the renderer state without changing it", async () => {
    const renderer = {
        enabled: false,
        enable() {
            this.enabled = true;
        },
        disable() {
            this.enabled = false;
        },
        isEnabled() {
            return this.enabled;
        },
    };
    const {listener} = await installBridge(renderer);

    const result = sendMessage(listener, {channel: CHANNEL, action: "get-state"});

    assert.equal(result.returnValue, undefined);
    assert.equal(result.responseCount, 1);
    assert.equal(result.response.ok, true);
    assert.equal(result.response.enabled, false);
    assert.equal(renderer.enabled, false);
});

test("reports unavailable before initialization and current state after enable and disable", async () => {
    const {listener, context} = await installBridge(undefined);
    const earlyState = sendMessage(listener, {channel: CHANNEL, action: "get-state"});

    assert.equal(earlyState.responseCount, 1);
    assert.equal(earlyState.response.ok, false);
    assert.equal(earlyState.response.error, "renderer-unavailable");

    const calls = [];
    const renderer = {
        enabled: false,
        enable(theme) {
            calls.push({action: "enable", theme});
            this.enabled = true;
        },
        disable() {
            calls.push({action: "disable"});
            this.enabled = false;
        },
        isEnabled() {
            return this.enabled;
        },
    };
    context.DarkReader = renderer;

    const readyState = sendMessage(listener, {channel: CHANNEL, action: "get-state"});
    const enabled = sendMessage(listener, {channel: CHANNEL, action: "set-enabled", enabled: true});
    const enabledAgain = sendMessage(listener, {channel: CHANNEL, action: "set-enabled", enabled: true});
    const disabled = sendMessage(listener, {channel: CHANNEL, action: "set-enabled", enabled: false});
    const disabledAgain = sendMessage(listener, {channel: CHANNEL, action: "set-enabled", enabled: false});
    const finalState = sendMessage(listener, {channel: CHANNEL, action: "get-state"});

    assert.equal(readyState.response.ok, true);
    assert.equal(readyState.response.enabled, false);
    assert.equal(enabled.responseCount, 1);
    assert.equal(enabled.response.enabled, true);
    assert.equal(enabledAgain.responseCount, 1);
    assert.equal(enabledAgain.response.enabled, true);
    assert.equal(disabled.responseCount, 1);
    assert.equal(disabled.response.enabled, false);
    assert.equal(disabledAgain.responseCount, 1);
    assert.equal(disabledAgain.response.enabled, false);
    assert.equal(finalState.response.enabled, false);
    assert.deepEqual(calls.map(({action}) => action), ["enable", "enable", "disable", "disable"]);
});

test("enables the renderer with the probe theme and reports its state", async () => {
    let receivedTheme;
    const renderer = {
        enabled: false,
        enable(theme) {
            receivedTheme = theme;
            this.enabled = true;
        },
        disable() {
            this.enabled = false;
        },
        isEnabled() {
            return this.enabled;
        },
    };
    const {listener} = await installBridge(renderer);

    const result = sendMessage(listener, {channel: CHANNEL, action: "set-enabled", enabled: true});

    assert.equal(receivedTheme.brightness, 100);
    assert.equal(receivedTheme.contrast, 100);
    assert.equal(receivedTheme.sepia, 0);
    assert.equal(result.returnValue, undefined);
    assert.equal(result.responseCount, 1);
    assert.equal(result.response.ok, true);
    assert.equal(result.response.enabled, true);
});

test("disables the renderer so its teardown can restore the page", async () => {
    let disableCalls = 0;
    const renderer = {
        enabled: true,
        enable() {
            this.enabled = true;
        },
        disable() {
            disableCalls += 1;
            this.enabled = false;
        },
        isEnabled() {
            return this.enabled;
        },
    };
    const {listener} = await installBridge(renderer);

    const result = sendMessage(listener, {channel: CHANNEL, action: "set-enabled", enabled: false});

    assert.equal(disableCalls, 1);
    assert.equal(result.returnValue, undefined);
    assert.equal(result.responseCount, 1);
    assert.equal(result.response.ok, true);
    assert.equal(result.response.enabled, false);
});

test("ignores messages for other extension features", async () => {
    let rendererCalls = 0;
    const renderer = {
        enable() {
            rendererCalls += 1;
        },
        disable() {
            rendererCalls += 1;
        },
        isEnabled() {
            rendererCalls += 1;
            return false;
        },
    };
    const {listener} = await installBridge(renderer);

    const result = sendMessage(listener, {channel: "unrelated", action: "set-enabled", enabled: true});
    assert.equal(result.returnValue, undefined);
    assert.equal(result.responseCount, 0);
    assert.equal(rendererCalls, 0);
});

test("ignores null and primitive requests and rejects malformed probe commands", async () => {
    const {listener} = await installBridge({
        enable() {},
        disable() {},
        isEnabled() {
            return false;
        },
    });

    assert.equal(sendMessage(listener, null).responseCount, 0);
    assert.equal(sendMessage(listener, "probe").responseCount, 0);
    assert.equal(sendMessage(listener, {channel: CHANNEL, action: "unknown"}).response.error, "invalid-request");
    assert.equal(sendMessage(listener, {channel: CHANNEL, action: "set-enabled", enabled: "yes"}).response.error, "invalid-request");
});

test("returns a bounded error when the renderer is unavailable or throws", async () => {
    const unavailable = await installBridge(undefined);
    const unavailableResponse = sendMessage(unavailable.listener, {channel: CHANNEL, action: "get-state"}).response;
    assert.equal(unavailableResponse.ok, false);

    const failing = await installBridge({
        enable() {
            throw new Error("engine detail stays in the page context");
        },
        disable() {},
        isEnabled() {
            return false;
        },
    });
    const failureResponse = sendMessage(failing.listener, {channel: CHANNEL, action: "set-enabled", enabled: true}).response;
    assert.equal(failureResponse.ok, false);

    const stateFailure = await installBridge({
        enable() {},
        disable() {},
        isEnabled() {
            throw new Error("state is unavailable");
        },
    });
    const stateResponse = sendMessage(stateFailure.listener, {channel: CHANNEL, action: "get-state"}).response;
    assert.equal(stateResponse.ok, false);
    assert.equal(stateResponse.error, "renderer-operation-failed");
});
