// At document_start the document element can exist before the head. The actual
// enable() can append its fallback stylesheet here. This realm has no CSS engine.
export function startDocument() {
    const children = new Set();
    const documentElement = {
        appendChild(node) { node.parentNode = this; children.add(node); },
        removeChild(node) { node.parentNode = null; children.delete(node); },
        removeAttribute() {},
    };
    const querySelectorAll = selector => [...children].filter(node =>
        selector.startsWith(".") && node.classList.contains(selector.slice(1)));
    return Object.assign(new EventTarget(), {
        documentElement, head: null, readyState: "loading", hidden: false, querySelectorAll,
        querySelector: selector => querySelectorAll(selector)[0] ?? null,
        createElement() {
            const classes = new Set();
            return {style: {}, classList: {add: name => classes.add(name), contains: name => classes.has(name)}};
        },
    });
}
