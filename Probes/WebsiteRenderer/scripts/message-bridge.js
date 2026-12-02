/**
 * Receives popup commands before the renderer bundle loads. The manifest keeps
 * this listener first so the experiment can detect messaging changes caused by
 * Dark Reader after it initializes.
 */
(() => {
    const CHANNEL = "website-renderer-probe";
    const THEME = Object.freeze({brightness: 100, contrast: 100, sepia: 0});
    const PREVIEW_THEME = {
        brightness: 76,
        contrast: 84,
        sepia: 4,
        darkSchemeBackgroundColor: "#202533",
        darkSchemeTextColor: "#687080",
    };
    const PREVIEW_FIXES = {invert: [".compatibility-fixture-mark"]};

    /** @type {(() => void) | undefined} */
    let stopCSSOM;

    /** @param {ProbeRenderer} renderer */
    function startCSSOM(renderer) {
        if (stopCSSOM || globalThis.location?.pathname !== "/fixture-csp.html" ||
            typeof renderer.refreshCSSOMProbeStyle !== "function") {
            return;
        }
        /** @type {number | null} */
        let frame = null;

        function onChange() {
            if (frame !== null) {
                return;
            }
            frame = globalThis.requestAnimationFrame(() => {
                frame = null;
                if (stopCSSOM !== stop || !renderer.isEnabled()) {
                    return;
                }
                const source = document.querySelector("style#site-cssom");
                if (source instanceof globalThis.HTMLStyleElement && source.sheet) {
                    renderer.refreshCSSOMProbeStyle(source);
                }
            });
        }

        function stop() {
            stopCSSOM = undefined;
            document.removeEventListener("website-renderer-cssom-change", onChange);
            if (frame !== null) {
                globalThis.cancelAnimationFrame(frame);
            }
            document.dispatchEvent(new globalThis.Event("website-renderer-cssom-stop"));
        }

        stopCSSOM = stop;
        document.addEventListener("website-renderer-cssom-change", onChange);
        document.dispatchEvent(new globalThis.Event("website-renderer-cssom-start"));
    }

    /**
     * Evaluates the synthetic inputs on their dedicated fixture. The other
     * pages use Safari's host access and the ordinary probe theme.
     * @param {"ordinary" | "preview"} intent
     * @returns {ProbeMessageResponse}
     */
    function activateRenderer(intent) {
        const renderer = globalThis.DarkReader;
        if (typeof renderer === "undefined") {
            return {ok: false, error: "renderer-unavailable"};
        }
        const isPreviewFixture = globalThis.location?.pathname === "/preview-fixture.html";
        if (isPreviewFixture) {
            const input = new URLSearchParams(globalThis.location.search);
            if (input.get("permission") !== "granted" ||
                input.get("access") !== "valid" ||
                input.get("pauseEverywhere") !== "off") {
                return {ok: false, error: "fixture-eligibility-blocked"};
            }
            if (intent === "ordinary" &&
                (input.get("savedPreference") !== "on" || input.get("nativeDark") !== "off")) {
                return {ok: false, error: "fixture-appearance-preserved"};
            }
            if (intent === "preview" && input.get("syntheticPreview") !== "1") {
                return {ok: false, error: "fixture-preview-not-requested"};
            }
        } else if (intent === "preview") {
            return {ok: false, error: "invalid-request"};
        }

        try {
            if (intent === "preview") {
                renderer.enable(PREVIEW_THEME, PREVIEW_FIXES);
            } else {
                renderer.enable(THEME);
                if (renderer.isEnabled()) {
                    startCSSOM(renderer);
                }
            }
            return {ok: true, enabled: renderer.isEnabled()};
        } catch {
            return {ok: false, error: "renderer-operation-failed"};
        }
    }

    /**
     * Handles only commands sent from this extension's popup to the active tab.
     *
     * @param {unknown} request
     * @param {unknown} _sender
     * @param {(response: ProbeMessageResponse) => void} sendResponse
     * @returns {undefined}
     */
    function handleMessage(request, _sender, sendResponse) {
        if (request === null || typeof request !== "object") {
            return undefined;
        }

        const message = /** @type {Record<string, unknown>} */ (request);
        if (message.channel !== CHANNEL) {
            return undefined;
        }
        const renderer = globalThis.DarkReader;
        /** @type {ProbeMessageResponse} */
        let response;
        /** @type {unknown} */
        if (typeof renderer === "undefined") {
            response = {ok: false, error: "renderer-unavailable"};
        } else if (message.action === "get-state") {
            try {
                response = {ok: true, enabled: renderer.isEnabled()};
            } catch {
                response = {ok: false, error: "renderer-operation-failed"};
            }
        } else if (message.action !== "set-enabled" || typeof message.enabled !== "boolean") {
            response = {ok: false, error: "invalid-request"};
        } else if (message.enabled) {
            response = activateRenderer("ordinary");
        } else {
            try {
                stopCSSOM?.();
                renderer.disable();
                response = {ok: true, enabled: renderer.isEnabled()};
            } catch {
                response = {ok: false, error: "renderer-operation-failed"};
            }
        }

        sendResponse(response);
        return undefined;
    }

    globalThis.activateProbePreview = () => activateRenderer("preview");
    browser.runtime.onMessage.addListener(handleMessage);
})();
