import type {
  PopupFixture,
  Preferences,
  SaveScope,
  Theme,
} from '../shared/fixture';
import {
  defaultPreferences,
  loadPreferences,
  savePreferences,
  scopeLabel,
  themeLabel,
} from '../shared/fixture';

export function mountReferencePopup(
  root: HTMLElement,
  fixture: PopupFixture,
): void {
  const main = required(
    root.querySelector<HTMLElement>('[data-evaluation-ready]'),
    '[data-evaluation-ready]',
  );
  const form = required(root.querySelector<HTMLFormElement>('form'), 'form');
  const enabledInput = required(
    root.querySelector<HTMLInputElement>('#enabled'),
    '#enabled',
  );
  const themeInput = required(
    root.querySelector<HTMLSelectElement>('#theme'),
    '#theme',
  );
  const scopeInput = required(
    root.querySelector<HTMLSelectElement>('#scope'),
    '#scope',
  );
  const brightnessInput = required(
    root.querySelector<HTMLInputElement>('#brightness'),
    '#brightness',
  );
  const linkColorInput = required(
    root.querySelector<HTMLInputElement>('#link-color'),
    '#link-color',
  );
  const brightnessOutput = required(
    root.querySelector<HTMLOutputElement>('#brightness-value'),
    '#brightness-value',
  );
  const saveButton = required(
    root.querySelector<HTMLButtonElement>('button[type="submit"]'),
    'button[type="submit"]',
  );
  const status = required(
    root.querySelector<HTMLElement>('[role="status"]'),
    '[role="status"]',
  );
  const error = required(
    root.querySelector<HTMLElement>('[role="alert"]'),
    '[role="alert"]',
  );
  const previewScope = required(
    root.querySelector<HTMLElement>('[data-preview-scope]'),
    '[data-preview-scope]',
  );
  const previewSample = required(
    root.querySelector<SVGSVGElement>('#preview-sample'),
    '#preview-sample',
  );
  const previewLink = required(
    root.querySelector<SVGTextElement>('[data-preview-link]'),
    '[data-preview-link]',
  );
  const savedEnabled = required(
    root.querySelector<HTMLElement>('[data-saved-enabled]'),
    '[data-saved-enabled]',
  );
  const savedTheme = required(
    root.querySelector<HTMLElement>('[data-saved-theme]'),
    '[data-saved-theme]',
  );
  const savedScope = required(
    root.querySelector<HTMLElement>('[data-saved-scope]'),
    '[data-saved-scope]',
  );
  const savedBrightness = required(
    root.querySelector<HTMLElement>('[data-saved-brightness]'),
    '[data-saved-brightness]',
  );
  const savedLinkColor = required(
    root.querySelector<HTMLElement>('[data-saved-link-color]'),
    '[data-saved-link-color]',
  );
  const redSlope = required(
    root.querySelector<SVGFEFuncRElement>('feFuncR'),
    'feFuncR',
  );
  const greenSlope = required(
    root.querySelector<SVGFEFuncGElement>('feFuncG'),
    'feFuncG',
  );
  const blueSlope = required(
    root.querySelector<SVGFEFuncBElement>('feFuncB'),
    'feFuncB',
  );

  let preferences = { ...defaultPreferences };
  let savedPreferences = { ...defaultPreferences };
  let loadState: 'loading' | 'ready' | 'error' = 'loading';
  let saveState: 'idle' | 'saving' | 'saved' | 'error' = 'idle';
  const controls = [
    enabledInput,
    themeInput,
    scopeInput,
    brightnessInput,
    linkColorInput,
    saveButton,
  ];

  function setStatus(message: string) {
    status.textContent = message;
    status.hidden = message.length === 0;
  }

  function setError(message: string) {
    error.textContent = message;
    error.hidden = message.length === 0;
  }

  function updateDisabledState() {
    const disabled = loadState !== 'ready' || saveState === 'saving';
    for (const control of controls) {
      control.disabled = disabled;
    }
  }

  function readPreferences(): Preferences {
    return {
      enabled: enabledInput.checked,
      theme: themeInput.value as Theme,
      scope: scopeInput.value as SaveScope,
      brightness: Number(brightnessInput.value),
      linkColor: linkColorInput.value,
    };
  }

  function writePreferences(value: Preferences) {
    enabledInput.checked = value.enabled;
    themeInput.value = value.theme;
    scopeInput.value = value.scope;
    brightnessInput.value = String(value.brightness);
    linkColorInput.value = value.linkColor;
    brightnessOutput.value = `${value.brightness}%`;
    brightnessOutput.textContent = `${value.brightness}%`;
  }

  function renderSavedValues() {
    savedEnabled.textContent = savedPreferences.enabled ? 'On' : 'Off';
    savedTheme.textContent = themeLabel(savedPreferences.theme);
    savedScope.textContent = scopeLabel(savedPreferences.scope);
    savedBrightness.textContent = `${savedPreferences.brightness}%`;
    savedLinkColor.textContent = savedPreferences.linkColor;
  }

  function renderPreview() {
    const label =
      `Sample page preview: ${themeLabel(preferences.theme)} theme, ` +
      `${preferences.brightness}% brightness, ${scopeLabel(preferences.scope)}.`;

    previewSample.setAttribute('aria-label', label);
    previewSample.dataset.theme = preferences.theme;
    previewSample.dataset.brightness = String(preferences.brightness);
    previewSample.dataset.enabled = preferences.enabled ? 'true' : 'false';
    previewScope.textContent = `Preview scope: ${scopeLabel(preferences.scope)}`;
    previewLink.setAttribute('fill', preferences.linkColor);
    const slope = String(preferences.brightness / 100);
    redSlope.setAttribute('slope', slope);
    greenSlope.setAttribute('slope', slope);
    blueSlope.setAttribute('slope', slope);
  }

  function updatePreviewFromControls() {
    preferences = readPreferences();
    saveState = 'idle';
    setStatus('');
    setError('');
    brightnessOutput.value = `${preferences.brightness}%`;
    brightnessOutput.textContent = `${preferences.brightness}%`;
    renderPreview();
  }

  function handleInput() {
    if (loadState === 'ready' && saveState !== 'saving') {
      updatePreviewFromControls();
    }
  }

  async function handleSubmit(event: SubmitEvent) {
    event.preventDefault();

    if (loadState !== 'ready' || saveState === 'saving') {
      return;
    }

    saveState = 'saving';
    setError('');
    setStatus('Saving preferences…');
    updateDisabledState();

    try {
      savedPreferences = await savePreferences(fixture, preferences);
      saveState = 'saved';
      renderSavedValues();
      setStatus(`Preferences saved for ${scopeLabel(savedPreferences.scope)}.`);
    } catch {
      saveState = 'error';
      setStatus('');
      setError('Could not save preferences.');
    }

    updateDisabledState();
  }

  form.addEventListener('submit', (event) => {
    void handleSubmit(event);
  });
  for (const input of [enabledInput, themeInput, scopeInput]) {
    input.addEventListener('change', handleInput);
  }
  brightnessInput.addEventListener('input', handleInput);
  linkColorInput.addEventListener('input', handleInput);
  linkColorInput.addEventListener('change', handleInput);

  setStatus('Loading preferences…');
  setError('');
  void loadPreferences(fixture).then(
    (loadedPreferences) => {
      savedPreferences = { ...loadedPreferences };
      preferences = { ...loadedPreferences };
      writePreferences(preferences);
      renderSavedValues();
      renderPreview();
      loadState = 'ready';
      setStatus('');
      updateDisabledState();
      main.dataset.evaluationReadyAtMs = performance.now().toFixed(1);
      main.dataset.evaluationReady = 'true';
    },
    () => {
      loadState = 'error';
      setStatus('');
      setError('Could not load preferences.');
      updateDisabledState();
    },
  );
}

function required<ElementType extends Element>(
  element: ElementType | null,
  selector: string,
): ElementType {
  if (!element) {
    throw new Error(`The HTML reference is missing ${selector}.`);
  }

  return element;
}
