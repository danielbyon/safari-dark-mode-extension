(() => {
    const history = globalThis.navigation;
    if (globalThis.top !== globalThis || typeof history?.addEventListener !== "function" ||
        !eligible(globalThis.location.href)) {
        return;
    }

    const channel = "website-renderer-probe";
    let retired = false;

    // Match document identity independently of Safari's host-level access.
    function eligible(href) {
        if (typeof href !== "string") return false;
        const url = new URL(href);
        if (url.username || url.password) return false;
        if (url.origin === "https://en.wikipedia.org") {
            return url.pathname === "/w/index.php" && url.search === "?title=Color_vision&oldid=1388237252";
        }
        if (url.origin === "https://developer.mozilla.org") {
            return url.pathname === "/en-US/docs/Web/HTML/Reference/Elements/input" && !url.search;
        }
        if (url.origin !== "https://www.openstreetmap.org" || url.pathname !== "/" || url.search) return false;
        const match = /^#map=(15|16)\/(\d+\.\d+)\/(-\d+\.\d+)(?:&layers=M)?$/.exec(url.hash);
        if (!match) return false;
        const latitude = Number(match[2]);
        const longitude = Number(match[3]);
        return latitude >= 51.47 && latitude <= 51.55 && longitude >= -0.17 && longitude <= -0.08;
    }

    function initializeRenderer() {
        /* Insert frozen renderer here */
    }

    function stopRenderer() {
        try {
            globalThis.DarkReader?.disable();
            return true;
        } catch {
            retired = true;
            return false;
        }
    }

    function retire() {
        retired = true;
        stopRenderer();
    }

    function verifyLocation() {
        if (!eligible(globalThis.location.href)) retire();
        return !retired;
    }

    history.addEventListener("navigate", ({destination}) => {
        if (!destination?.sameDocument || !eligible(destination.url)) retire();
    });
    history.addEventListener("currententrychange", verifyLocation);
    globalThis.addEventListener("pagehide", retire);
    globalThis.addEventListener("pageshow", verifyLocation);

    browser.runtime.onMessage.addListener((message, _sender, reply) => {
        if (message?.channel !== channel) return undefined;
        try {
            if (!verifyLocation()) {
                reply({ok: false, error: "document-outside-comparison"});
            } else if (message.action === "get-state") {
                reply({ok: true, enabled: globalThis.DarkReader?.isEnabled() ?? false});
            } else if (message.action === "set-enabled" && typeof message.enabled === "boolean") {
                if (message.enabled) {
                    try {
                        if (!globalThis.DarkReader) initializeRenderer();
                        globalThis.DarkReader.enable({brightness: 100, contrast: 100, sepia: 0});
                    } catch {
                        stopRenderer();
                        reply({ok: false, error: "renderer-operation-failed"});
                        return undefined;
                    }
                } else if (!stopRenderer()) {
                    reply({ok: false, error: "renderer-operation-failed"});
                    return undefined;
                }
                reply({ok: true, enabled: globalThis.DarkReader?.isEnabled() ?? false});
            } else {
                reply({ok: false, error: "invalid-request"});
            }
        } catch {
            reply({ok: false, error: "renderer-operation-failed"});
        }
        return undefined;
    });
})();
