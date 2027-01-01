// A link can wrap a content image, so containment alone does not make it an icon.
const CONTENT_IMAGE_SELECTOR = [
    'img[alt]:not([alt=""]):not([aria-hidden="true"]):not([role="presentation"]):not([role="none"]):not(nav img):not([role="navigation"] img):not(button img):not([role="button"] img)',
    // Preserve charts and inline SVG graphics that rely on authored color contrast.
    '[role="img"][aria-label]:not([aria-label=""]):not([aria-hidden="true"]):not(canvas):not(svg):not(:has(canvas)):not(:has(svg)):not(nav [role="img"]):not([role="navigation"] [role="img"]):not(button [role="img"]):not([role="button"] [role="img"])',
    '[role="img"][aria-labelledby]:not([aria-labelledby=""]):not([aria-hidden="true"]):not(canvas):not(svg):not(:has(canvas)):not(:has(svg)):not(nav [role="img"]):not([role="navigation"] [role="img"]):not(button [role="img"]):not([role="button"] [role="img"])',
].join(",\n");
const TEXT_LINK_SELECTOR = "a:link:not(:has(img, svg, canvas, [role='img'])), a:visited:not(:has(img, svg, canvas, [role='img']))";
const FORM_CONTROL_SELECTOR = "button, input:not([type='image']), select, textarea";

function isColor(value) {
    if (typeof value !== "string") return false;
    const candidate = value.trim();
    // The pinned renderer does not strip CSS comments accepted by CSS.supports.
    if (candidate.includes("/*") || /^(currentcolor|inherit|initial|unset|revert|revert-layer)$/i.test(candidate) || /var\s*\(/i.test(candidate)) {
        return false;
    }
    if (/^#[\da-f]{3}(?:[\da-f]{3})?$/i.test(value)) return true;
    return typeof globalThis.CSS?.supports === "function" && globalThis.CSS.supports("color", candidate);
}

function isFiniteNumber(value) {
    return typeof value === "number" && Number.isFinite(value);
}

function validateAppearance(appearance) {
    if (!appearance || typeof appearance !== "object" || Array.isArray(appearance)) {
        throw new TypeError("A resolved appearance is required");
    }
    if (appearance.mode !== "adaptive" && appearance.mode !== "palette") {
        throw new TypeError("The appearance mode is invalid");
    }
    for (const field of ["background", "text", "link"]) {
        if (!isColor(appearance[field])) throw new TypeError(`The ${field} color is invalid`);
    }
    const ranges = {
        brightness: [0, 200],
        contrast: [0, 200],
        saturation: [0, 200],
        warmth: [0, 100],
        imageDimming: [0, 100],
    };
    for (const [field, [minimum, maximum]] of Object.entries(ranges)) {
        if (!isFiniteNumber(appearance[field])) throw new TypeError(`The ${field} adjustment is invalid`);
        if (appearance[field] < minimum || appearance[field] > maximum) {
            throw new RangeError(`The ${field} adjustment is outside the render-supported range`);
        }
    }
}

function compatibilityStyles(fix) {
    if (fix === undefined || fix === null) return {css: ""};
    if (
        typeof fix !== "object" || Array.isArray(fix) ||
        typeof fix.version !== "string" || fix.version.length === 0 ||
        typeof fix.css !== "string"
    ) {
        throw new TypeError("A bundled compatibility fix must have a version and CSS");
    }
    return {css: fix.css, version: fix.version};
}

/** Map the resolved appearance to the pinned renderer while preserving site-authored per-element declarations. */
function createAppearanceConfiguration(appearance, compatibilityFix) {
    validateAppearance(appearance);
    const compatibility = compatibilityStyles(compatibilityFix);
    const rules = [];

    const linkTransforms = [
        `brightness(${appearance.brightness / 100})`,
        `contrast(${appearance.contrast / 100})`,
        `saturate(${appearance.saturation / 100})`,
        `sepia(${appearance.warmth / 100})`,
    ].join(" ");
    rules.push(`${TEXT_LINK_SELECTOR} { color: ${appearance.link} !important; filter: ${linkTransforms} !important; }`);
    rules.push(`${FORM_CONTROL_SELECTOR} { border-color: currentColor !important; }`);

    if (appearance.imageDimming !== 0) {
        const brightness = 1 - appearance.imageDimming / 100;
        rules.push(`${CONTENT_IMAGE_SELECTOR} { filter: brightness(${brightness}) !important; }`);
    }
    if (compatibility.css.length > 0) rules.push(compatibility.css);

    // The renderer adapts page content first; explicit background and text roles then anchor both modes.
    const configuration = {
        strategy: appearance.mode,
        theme: {
            mode: 1,
            brightness: appearance.brightness,
            contrast: appearance.contrast,
            saturation: appearance.saturation,
            sepia: appearance.warmth,
            darkSchemeBackgroundColor: appearance.background,
            darkSchemeTextColor: appearance.text,
        },
        // Skip per-element inline overrides; generated styles and root variables still affect computed appearance.
        fixes: {
            css: rules.join("\n"),
            ignoreInlineStyle: ["*"],
        },
    };
    if (compatibility.version) configuration.compatibilityVersion = compatibility.version;
    return configuration;
}

/** Apply the resolved appearance through the maintained renderer's managed lifetime. */
function createAppearanceEffect({
    document,
    renderer = globalThis.DarkReader,
    appearance,
    url,
    isCurrent,
    compatibilityFixesForURL,
    resourceLoader,
    inlineStyles,
}) {
    if (typeof isCurrent !== "function") throw new TypeError("An authority predicate is required");

    const current = () => {
        try {
            return isCurrent() === true;
        } catch {
            return false;
        }
    };
    const inactive = () => false;
    const websiteRenderer = globalThis.WebsiteRenderer;
    if (typeof websiteRenderer?.createAppliedEffect !== "function") {
        throw new TypeError("The maintained renderer effect is unavailable");
    }

    if (!current()) {
        return websiteRenderer.createAppliedEffect({document, renderer, isCurrent: inactive, resourceLoader});
    }

    let compatibilityFix;
    if (typeof compatibilityFixesForURL === "function" && typeof url === "string" && current()) {
        try {
            compatibilityFix = compatibilityFixesForURL(url);
        } catch {
            compatibilityFix = undefined;
        }
    }
    if (!current()) {
        return websiteRenderer.createAppliedEffect({document, renderer, isCurrent: inactive, resourceLoader});
    }

    const configuration = createAppearanceConfiguration(appearance, compatibilityFix);
    const activeInlineStyles = inlineStyles ?? websiteRenderer.createInlineStyleLease({
        document,
        isCurrent: current,
        outputOwnership: renderer?.outputOwnership,
    });
    const effect = websiteRenderer.createAppliedEffect({
        document,
        renderer,
        enableArguments: [configuration.theme, configuration.fixes],
        resourceLoader,
        isCurrent: current,
        inlineStyles: activeInlineStyles,
    });
    return {...effect, configuration};
}

globalThis.WebsiteRenderer ??= {};
globalThis.WebsiteRenderer.createAppearanceConfiguration = createAppearanceConfiguration;
globalThis.WebsiteRenderer.createAppearanceEffect = createAppearanceEffect;
