const updateButton = document.getElementById("update-site-state");
const siteState = document.getElementById("site-state");
const dynamicContent = document.getElementById("dynamic-content");

const siteMetadata = document.getElementById("site-owned-darkreader-meta");
const themeColorState = document.getElementById("theme-color-state");
const siteMetadataState = document.getElementById("site-metadata-state");
const stylesheetState = document.getElementById("stylesheet-state");
const focusState = document.getElementById("focus-state");

function updateAuthoredState() {
    const themeColor = document.querySelector('meta[name="theme-color"]');
    themeColorState.textContent = themeColor?.content || "missing";
    siteMetadataState.textContent = siteMetadata?.isConnected ? siteMetadata.content : "missing";
    const latestStylesheet = document.getElementById("site-authored-update");
    const lookalikeStylesheet = document.getElementById("site-owned-lookalike");
    stylesheetState.textContent = [
        latestStylesheet?.isConnected ? "latest update present" : "latest update missing",
        lookalikeStylesheet?.isConnected ? "site-owned marker present" : "site-owned marker missing",
    ].join("; ");
}

updateButton.addEventListener("click", () => {
    let authoredStylesheet = document.getElementById("site-authored-update");
    if (!authoredStylesheet) {
        authoredStylesheet = document.createElement("link");
        authoredStylesheet.id = "site-authored-update";
        authoredStylesheet.rel = "stylesheet";
        authoredStylesheet.href = "/fixture-latest.css";
        document.head.append(authoredStylesheet);
    }

    siteState.textContent = "Website added a stylesheet and updated its metadata.";
    dynamicContent.textContent = "This paragraph was added by the website while dark mode was enabled.";
    document.querySelector('meta[name="theme-color"]').content = "#ffd8a8";
    siteMetadata.content = "site-authored-updated";
    updateAuthoredState();
});

function updateFocusState() {
    focusState.textContent = document.activeElement?.id || "body";
}

document.addEventListener("focusin", updateFocusState);
document.addEventListener("focusout", () => setTimeout(updateFocusState));
window.addEventListener("focus", updateFocusState);
updateFocusState();
updateAuthoredState();

new MutationObserver(updateAuthoredState).observe(document.head, {
    attributes: true,
    childList: true,
    subtree: true,
});

const cssomSheet = document.getElementById("site-cssom").sheet;
document.getElementById("change-cssom").addEventListener("click", (event) => {
    cssomSheet.cssRules[0].style.setProperty("background-color", "#f5a623");
    event.currentTarget.disabled = true;
});
document.getElementById("insert-cssom").addEventListener("click", (event) => {
    cssomSheet.insertRule("#cssom-insert-target { background-color: #d5eaff; color: #102035; }", cssomSheet.cssRules.length);
    event.currentTarget.disabled = true;
});
