import "../src/inline-style-lease.mjs";
import "../src/applied-effect.mjs";

export function loadRuntime(window) {
    window.WebsiteRenderer = globalThis.WebsiteRenderer;
    return window.WebsiteRenderer;
}
