/** Displays the result of an explicit preview on the synthetic fixture. */
(() => {
    const status = document.getElementById("preview-result");
    if (!status) {
        return;
    }

    const result = globalThis.activateProbePreview();
    if (result.ok) {
        status.textContent = result.enabled
            ? "Synthetic preview enabled with its bundled compatibility fix."
            : "Renderer did not enable the synthetic preview.";
    } else if (result.error === "fixture-preview-not-requested") {
        status.textContent = "Synthetic preview was not requested.";
    } else if (result.error === "fixture-eligibility-blocked") {
        status.textContent = "Synthetic preview blocked by an eligibility gate.";
    } else {
        status.textContent = "Renderer failed to enable the synthetic preview.";
    }
})();
