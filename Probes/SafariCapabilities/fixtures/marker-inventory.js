(() => {
  const params = new URLSearchParams(location.search);
  const modes = params.getAll("marker");
  const inline = modes.length === 1 && modes[0] === "inline";
  const id = name => document.getElementById(name);
  const labels = new Map();
  let a, b, c, marker;
  let setupError;

  function siteSheet(label, declaration) {
    const sheet = new CSSStyleSheet();
    sheet.replaceSync(`#site-swatch { ${declaration} }`);
    labels.set(sheet, label);
    return sheet;
  }

  try {
    // Install A and B during parsing, before the operator enables the marker.
    a = siteSheet("A", "color: #184674");
    b = siteSheet("B", "color: #26734d");
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, a, b];
  } catch (error) {
    setupError = error.name;
  }

  function sample(action) {
    const sheets = document.adoptedStyleSheets;
    // On a clean constructed trial, the sole addition after A and B is the marker
    // candidate. Keep its first reference so a replacement stays visible as "other".
    if (!inline && !marker && !setupError && sheets.length === 3 &&
        sheets[0] === a && sheets[1] === b && !labels.has(sheets[2])) {
      marker = sheets[2];
      labels.set(marker, "M");
    }
    const root = getComputedStyle(document.documentElement);
    const swatch = getComputedStyle(id("site-swatch"));
    const record = {
      action, arm: inline ? "inline" : "constructed", policy: params.get("csp") === "strict" ? "strict" : "ordinary",
      timeOrigin: performance.timeOrigin, ms: Math.round(performance.now()), setupError: setupError ?? null,
      order: sheets ? Array.from(sheets, sheet => labels.get(sheet) ?? "other") : null,
      markerCount: marker ? sheets.filter(sheet => sheet === marker).length : null,
      adoptedCount: sheets?.length ?? null, styleElementCount: document.querySelectorAll("style").length,
      lightMedia: id("sheet-a").media,
      root: { color: root.color, background: root.backgroundColor, scheme: root.colorScheme },
      swatch: { color: swatch.color, background: swatch.backgroundColor },
    };
    id("samples").append(`${JSON.stringify(record)}\n`);
  }

  id("sample").addEventListener("click", () => sample("sample"));
  id("reorder").addEventListener("click", () => {
    sample("before-reorder");
    const sheets = document.adoptedStyleSheets;
    if (setupError || sheets[0] !== a || sheets[1] !== b ||
        (inline ? sheets.length !== 2 : !marker || sheets.length !== 3 || sheets[2] !== marker)) {
      sample("unexpected-order");
      return;
    }
    try {
      // C supplies a background that survives reordering. A now wins the foreground.
      c ??= siteSheet("C", "background-color: #f5db91");
      document.adoptedStyleSheets = inline ? [b, c, a] : [b, marker, c, a];
    } catch (error) {
      sample(`reorder-failed-${error.name}`);
      return;
    }
    sample("reordered");
  });
  id("dark").addEventListener("click", () => {
    sample("before-dark");
    try {
      // Introduce a new source after activation. Switching both sheets in one turn
      // lets the next inventory read see one active root color-scheme declaration.
      const dark = new CSSStyleSheet();
      dark.replaceSync(":root { color-scheme: dark; color: #fafafa; background-color: #182332; }");
      labels.set(dark, "D");
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, dark];
      id("sheet-a").media = "not all";
      id("dark").disabled = true;
    } catch (error) {
      sample(`dark-switch-failed-${error.name}`);
      return;
    }
    sample("dark-selected");
  });
  sample("ready");
})();
