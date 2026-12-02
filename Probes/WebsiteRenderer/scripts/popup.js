/**
 * Controls the renderer through a direct popup-to-tab message. Tabs without
 * the fixture content script remain unavailable and receive no host grant.
 */
(() => {
    const CHANNEL = "website-renderer-probe";
    const button = /** @type {HTMLButtonElement | null} */ (document.getElementById("toggle"));
    const status = document.getElementById("status");

    if (!button || !status) {
        return;
    }

    const activeButton = button;
    const statusElement = status;
    let enabledState = false;

    /**
     * @param {unknown} response
     * @returns {response is {ok: true, enabled: boolean}}
     */
    function isStateResponse(response) {
        if (response === null || typeof response !== "object") {
            return false;
        }
        const result = /** @type {Record<string, unknown>} */ (response);
        return result.ok === true && typeof result.enabled === "boolean";
    }

    /**
     * @param {"get-state" | "set-enabled"} action
     * @param {boolean=} enabled
     * @returns {Promise<unknown>}
     */
    async function sendToActiveTab(action, enabled) {
        const [tab] = await browser.tabs.query({active: true, currentWindow: true});
        const tabId = tab?.id;
        if (typeof tabId !== "number") {
            throw new Error("No active tab is available.");
        }

        const message = {channel: CHANNEL, action};
        if (typeof enabled === "boolean") {
            Object.assign(message, {enabled});
        }
        return browser.tabs.sendMessage(tabId, message);
    }

    function showUnavailable() {
        activeButton.disabled = true;
        activeButton.textContent = "Enable dark mode";
        statusElement.textContent = "Open the local fixture to use this probe.";
    }

    /**
     * @param {unknown} response
     */
    function showActivationFailure(response) {
        const error = response && typeof response === "object" && "error" in response
            ? response.error
            : undefined;
        if (error === "fixture-eligibility-blocked") {
            statusElement.textContent = "A fixture eligibility setting blocked dark mode.";
        } else if (error === "fixture-appearance-preserved") {
            statusElement.textContent = "The fixture’s appearance settings kept dark mode off.";
        } else {
            showUnavailable();
        }
    }

    /**
     * @param {boolean} enabled
     */
    function showState(enabled) {
        enabledState = enabled;
        activeButton.disabled = false;
        activeButton.textContent = enabled ? "Disable dark mode" : "Enable dark mode";
        statusElement.textContent = enabled ? "Dark Reader is enabled." : "Dark Reader is disabled.";
    }

    async function refreshState() {
        try {
            const response = await sendToActiveTab("get-state");
            if (!isStateResponse(response)) {
                showUnavailable();
                return;
            }
            showState(response.enabled);
        } catch {
            showUnavailable();
        }
    }

    activeButton.addEventListener("click", async () => {
        activeButton.disabled = true;
        statusElement.textContent = "Updating the page…";
        try {
            const response = await sendToActiveTab("set-enabled", !enabledState);
            if (!isStateResponse(response)) {
                showActivationFailure(response);
                return;
            }
            showState(response.enabled);
        } catch {
            showUnavailable();
        }
    });

    void refreshState();
})();
