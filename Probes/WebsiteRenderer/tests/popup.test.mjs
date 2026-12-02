import assert from "node:assert/strict";
import test from "node:test";
import {URLSearchParams} from "node:url";
import {FakeElement, flushPopupWork, loadClassicScript} from "./helpers.mjs";

async function openPopup({
    queryResult = [{id: 12}],
    initialEnabled = false,
    hasContentScript = true,
    transformResponse = (response) => response,
    rejectAfterInitialState = false,
    holdToggleResponse = false,
    fixtureSearch,
} = {}) {
    const button = new FakeElement();
    const status = new FakeElement();
    const calls = [];
    const renderer = {
        enabled: initialEnabled,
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
    let contentListener;
    const pendingToggleResponses = [];
    if (hasContentScript) {
        const contentBrowser = {
            runtime: {
                onMessage: {
                    addListener(listener) {
                        contentListener = listener;
                    },
                },
            },
        };
        await loadClassicScript("scripts/message-bridge.js", {
            browser: contentBrowser,
            DarkReader: renderer,
            URLSearchParams,
            location: fixtureSearch === undefined ? undefined : {pathname: "/preview-fixture.html", search: fixtureSearch},
        });
    }

    const browser = {
        tabs: {
            async query(options) {
                calls.push({kind: "query", options});
                return queryResult;
            },
            async sendMessage(tabId, message) {
                calls.push({kind: "send", tabId, message});
                if (!contentListener) {
                    throw new Error("No content script received this message.");
                }
                if (rejectAfterInitialState && calls.filter((call) => call.kind === "send").length > 1) {
                    throw new Error("The content script stopped responding.");
                }
                return new Promise((resolve, reject) => {
                    let responseCount = 0;
                    const deliver = () => {
                        try {
                            contentListener(message, {tab: {id: tabId}}, (response) => {
                                responseCount += 1;
                                resolve(transformResponse(response, message));
                            });
                        } catch (error) {
                            reject(error);
                        }
                        if (responseCount === 0) {
                            resolve(undefined);
                        }
                    };
                    if (holdToggleResponse && message.action === "set-enabled") {
                        pendingToggleResponses.push(deliver);
                    } else {
                        deliver();
                    }
                });
            },
        },
    };
    const document = {
        getElementById(id) {
            return id === "toggle" ? button : status;
        },
    };

    await loadClassicScript("scripts/popup.js", {browser, document});
    await flushPopupWork();

    return {
        button,
        status,
        calls,
        renderer,
        releasePendingToggleResponses() {
            for (const deliver of pendingToggleResponses.splice(0)) {
                deliver();
            }
        },
    };
}

test("reads state through a callback reply from the active content script", async () => {
    const popup = await openPopup({initialEnabled: true});

    assert.equal(popup.button.disabled, false);
    assert.equal(popup.button.textContent, "Disable dark mode");
    assert.equal(popup.status.textContent, "Dark Reader is enabled.");
    assert.equal(popup.calls[0].kind, "query");
    assert.equal(popup.calls[1].kind, "send");
    assert.equal(popup.calls[1].tabId, 12);
    assert.equal(popup.calls[1].message.action, "get-state");
});

test("toggles the renderer through the direct popup-to-tab path", async () => {
    const popup = await openPopup();

    await popup.button.click();

    const toggleCall = popup.calls.find((call) => call.message?.action === "set-enabled");
    assert.equal(toggleCall?.tabId, 12);
    assert.equal(toggleCall?.message.enabled, true);
    assert.equal(popup.renderer.enabled, true);
    assert.equal(popup.button.textContent, "Disable dark mode");
    assert.equal(popup.status.textContent, "Dark Reader is enabled.");
});

test("does not send a second toggle while the first message is pending", async () => {
    const popup = await openPopup({holdToggleResponse: true});

    const firstClick = popup.button.click();
    await flushPopupWork();
    assert.equal(popup.button.disabled, true);
    assert.equal(popup.status.textContent, "Updating the page…");
    const secondClick = popup.button.click();
    const toggleCalls = popup.calls.filter((call) => call.message?.action === "set-enabled");
    assert.equal(toggleCalls.length, 1);
    assert.equal(popup.renderer.enabled, false);

    popup.releasePendingToggleResponses();
    await Promise.all([firstClick, secondClick]);

    assert.equal(popup.renderer.enabled, true);
    assert.equal(popup.status.textContent, "Dark Reader is enabled.");
});

test("disables the toolbar action when the active tab has no probe listener", async () => {
    const popup = await openPopup({hasContentScript: false});

    assert.equal(popup.button.disabled, true);
    assert.match(popup.status.textContent, /local fixture/);
    assert.equal(popup.calls.some((call) => call.kind === "send"), true);
});

test("does not send a tab message when there is no active tab id", async () => {
    const popup = await openPopup({queryResult: [{}]});

    assert.equal(popup.button.disabled, true);
    assert.equal(popup.calls.some((call) => call.kind === "send"), false);
});

test("leaves the popup idle when its required controls are missing", async () => {
    let queries = 0;
    const browser = {
        tabs: {
            async query() {
                queries += 1;
                return [{id: 12}];
            },
        },
    };
    const document = {getElementById: () => null};

    await loadClassicScript("scripts/popup.js", {browser, document});

    assert.equal(queries, 0);
});

test("marks the fixture unavailable when a state response is invalid", async () => {
    const popup = await openPopup({
        transformResponse: (response, message) => message.action === "get-state" ? {ok: false} : response,
    });

    assert.equal(popup.button.disabled, true);
    assert.match(popup.status.textContent, /local fixture/);
});

test("recovers from an invalid toggle response", async () => {
    const popup = await openPopup({
        transformResponse: (response, message) => message.action === "set-enabled" ? {ok: false} : response,
    });

    await popup.button.click();

    assert.equal(popup.button.disabled, true);
    assert.match(popup.status.textContent, /local fixture/);
});

test("recovers when the content script stops responding during a toggle", async () => {
    const popup = await openPopup({rejectAfterInitialState: true});

    await popup.button.click();

    assert.equal(popup.button.disabled, true);
    assert.match(popup.status.textContent, /local fixture/);
});

test("reports that the synthetic gate blocked activation on the open fixture", async () => {
    const popup = await openPopup({
        fixtureSearch: "?permission=granted&access=valid&pauseEverywhere=on&savedPreference=on&nativeDark=off",
    });
    await popup.button.click();

    assert.equal(popup.renderer.enabled, false);
    assert.equal(popup.button.disabled, true);
    assert.equal(popup.status.textContent, "A fixture eligibility setting blocked dark mode.");
});

test("reports that the fixture kept its existing appearance", async () => {
    const popup = await openPopup({
        fixtureSearch: "?permission=granted&access=valid&pauseEverywhere=off&savedPreference=off&nativeDark=off",
    });
    await popup.button.click();

    assert.equal(popup.renderer.enabled, false);
    assert.equal(popup.button.disabled, true);
    assert.equal(popup.status.textContent, "The fixture’s appearance settings kept dark mode off.");
});
