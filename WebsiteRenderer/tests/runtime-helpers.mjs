import "../src/inline-style-lease.mjs";
import "../src/applied-effect.mjs";
import "../src/appearance-renderer.mjs";

export function loadRuntime(window) {
    window.WebsiteRenderer = globalThis.WebsiteRenderer;
    return window.WebsiteRenderer;
}
