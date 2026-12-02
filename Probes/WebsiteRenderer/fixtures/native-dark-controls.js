(() => {
    const initialState = new URLSearchParams(location.search).get("nativeFixture");
    if (initialState !== "on" && initialState !== "off") {
        return;
    }

    const root = document.documentElement;
    const card = document.querySelector(".card");
    const style = document.createElement("style");
    style.textContent = `
        .wp-dark-mode-active { color-scheme: dark; }
        .wp-dark-mode-active .card { background: #23334a; color: #e1eeff; }
    `;
    document.head.append(style);
    root.setAttribute("data-wp-dark-mode-preset", "fixture");

    const button = document.createElement("button");
    button.textContent = "Toggle website native dark";
    const state = document.createElement("output");
    state.id = "native-dark-state";
    card.append(button, state);

    let active = false;
    let deactivations = 0;
    let conflicts = 0;
    const updateStatus = () => {
        const marked = root.classList.contains("wp-dark-mode-active") &&
            root.getAttribute("data-wp-dark-mode-active") === "fixture";
        state.textContent = `Website dark markers: ${marked ? "on" : "off"}. Plugin deactivations: ${deactivations}. Conflict events: ${conflicts}.`;
    };
    function setNativeDark(next) {
        active = next;
        root.classList.toggle("wp-dark-mode-active", active);
        if (active) {
            root.setAttribute("data-wp-dark-mode-active", "fixture");
        } else {
            root.removeAttribute("data-wp-dark-mode-active");
        }
        updateStatus();
    }
    window.WPDarkMode = {
        deactivate() {
            deactivations++;
            setNativeDark(false);
        },
    };
    document.addEventListener("__darkreader__disableConflictingPlugins", () => {
        conflicts++;
        updateStatus();
    });
    new MutationObserver(updateStatus).observe(root, {
        attributes: true,
        attributeFilter: ["class", "data-wp-dark-mode-active"],
    });
    button.addEventListener("click", () => setNativeDark(!active));
    setNativeDark(initialState === "on");
})();
