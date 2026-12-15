<script lang="ts">
import { onMount, tick } from 'svelte';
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

type LoadState = 'loading' | 'ready' | 'error';
type SaveState = 'idle' | 'saving' | 'saved' | 'error';
type Props = {
  fixture: PopupFixture;
};

let { fixture }: Props = $props();
let preferences = $state<Preferences>({ ...defaultPreferences });
let savedPreferences = $state<Preferences>({ ...defaultPreferences });
let loadState = $state<LoadState>('loading');
let saveState = $state<SaveState>('idle');
let readyAtMs = $state('');

onMount(() => {
  let active = true;

  void loadPreferences(fixture).then(
    async (loadedPreferences) => {
      if (active) {
        preferences = loadedPreferences;
        savedPreferences = loadedPreferences;
        loadState = 'ready';
        await tick();
        if (active) {
          readyAtMs = performance.now().toFixed(1);
        }
      }
    },
    () => {
      if (active) {
        loadState = 'error';
      }
    },
  );

  return () => {
    active = false;
  };
});

function updatePreference<Key extends keyof Preferences>(
  key: Key,
  value: Preferences[Key],
) {
  if (saveState === 'saving') {
    return;
  }

  preferences = { ...preferences, [key]: value };
  saveState = 'idle';
}

async function handleSubmit(event: SubmitEvent) {
  event.preventDefault();

  if (loadState !== 'ready' || saveState === 'saving') {
    return;
  }

  saveState = 'saving';

  try {
    const saved = await savePreferences(fixture, preferences);
    savedPreferences = saved;
    saveState = 'saved';
  } catch {
    saveState = 'error';
  }
}

let disabled = $derived(loadState !== 'ready' || saveState === 'saving');
let statusMessage = $derived(
  loadState === 'loading'
    ? 'Loading preferences…'
    : saveState === 'saving'
      ? 'Saving preferences…'
      : saveState === 'saved'
        ? `Preferences saved for ${scopeLabel(savedPreferences.scope)}.`
        : '',
);
let errorMessage = $derived(
  loadState === 'error'
    ? 'Could not load preferences.'
    : saveState === 'error'
      ? 'Could not save preferences.'
      : '',
);
let previewLabel = $derived(
  `Sample page preview: ${themeLabel(preferences.theme)} theme, ` +
    `${preferences.brightness}% brightness, ${scopeLabel(preferences.scope)}.`,
);
</script>

<main
  class="popup"
  aria-labelledby="title"
  data-evaluation-ready={
    loadState === 'ready' && readyAtMs !== '' ? 'true' : 'false'
  }
  data-evaluation-ready-at-ms={readyAtMs}
>
  <h1 id="title">Dark Mode Preferences</h1>
  <p id="description">
    Adjust a sample appearance and choose where to save it.
  </p>
  <form class="controls" aria-describedby="description" onsubmit={handleSubmit}>
    <div class="control">
      <label class="toggle" for="enabled">
        <input
          id="enabled"
          name="enabled"
          type="checkbox"
          checked={preferences.enabled}
          {disabled}
          onchange={(event) =>
            updatePreference('enabled', event.currentTarget.checked)}
        />
        Enable dark mode
      </label>
    </div>
    <div class="control">
      <label for="theme">Theme</label>
      <select
        id="theme"
        name="theme"
        value={preferences.theme}
        {disabled}
        onchange={(event) =>
          updatePreference('theme', event.currentTarget.value as Theme)}
      >
        <option value="adaptive">Adaptive</option>
        <option value="light">Light</option>
        <option value="dark">Dark</option>
      </select>
    </div>
    <div class="control">
      <label for="scope">Save scope</label>
      <select
        id="scope"
        name="scope"
        value={preferences.scope}
        {disabled}
        onchange={(event) =>
          updatePreference('scope', event.currentTarget.value as SaveScope)}
      >
        <option value="website">This website</option>
        <option value="default">Default</option>
      </select>
    </div>
    <div class="control">
      <label for="brightness">Brightness</label>
      <input
        id="brightness"
        name="brightness"
        type="range"
        min="25"
        max="100"
        step="5"
        value={preferences.brightness}
        {disabled}
        aria-describedby="brightness-value"
        oninput={(event) =>
          updatePreference('brightness', Number(event.currentTarget.value))}
      />
      <output id="brightness-value" for="brightness">
        {preferences.brightness}%
      </output>
    </div>
    <div class="control">
      <label for="link-color">Link color</label>
      <input
        id="link-color"
        name="linkColor"
        type="color"
        value={preferences.linkColor}
        {disabled}
        oninput={(event) =>
          updatePreference('linkColor', event.currentTarget.value)}
      />
    </div>
    <button type="submit" {disabled}>Save preferences</button>
  </form>
  {#if statusMessage}
    <p
      role="status"
      aria-label="Preference status"
      aria-live="polite"
      aria-atomic="true"
    >
      {statusMessage}
    </p>
  {/if}
  {#if errorMessage}
    <p role="alert">{errorMessage}</p>
  {/if}
  <section class="preview" aria-labelledby="preview-title">
    <h2 id="preview-title">Live preview</h2>
    <p>Preview scope: {scopeLabel(preferences.scope)}</p>
    <svg
      class="preview-sample"
      viewBox="0 0 320 120"
      role="img"
      aria-label={previewLabel}
      data-theme={preferences.theme}
      data-brightness={preferences.brightness}
      data-enabled={preferences.enabled ? 'true' : 'false'}
    >
      <defs>
        <filter id="preview-brightness">
          <feComponentTransfer>
            <feFuncR type="linear" slope={preferences.brightness / 100} />
            <feFuncG type="linear" slope={preferences.brightness / 100} />
            <feFuncB type="linear" slope={preferences.brightness / 100} />
          </feComponentTransfer>
        </filter>
      </defs>
      <g filter="url(#preview-brightness)">
        <rect class="preview-background" width="320" height="120" />
        <text class="preview-copy" x="16" y="38">Sample page</text>
        <text class="preview-copy" x="16" y="68">
          Readable text sample
        </text>
        <text
          class="preview-link"
          data-preview-link="true"
          fill={preferences.linkColor}
          x="16"
          y="98"
        >
          Sample link
        </text>
      </g>
    </svg>
  </section>
  <section class="saved-summary" aria-labelledby="saved-title">
    <h2 id="saved-title">Saved values</h2>
    <dl class="saved-values">
      <div>
        <dt>Enabled</dt>
        <dd data-saved-enabled>{savedPreferences.enabled ? 'On' : 'Off'}</dd>
      </div>
      <div>
        <dt>Theme</dt>
        <dd data-saved-theme>{themeLabel(savedPreferences.theme)}</dd>
      </div>
      <div>
        <dt>Scope</dt>
        <dd data-saved-scope>{scopeLabel(savedPreferences.scope)}</dd>
      </div>
      <div>
        <dt>Brightness</dt>
        <dd data-saved-brightness>{savedPreferences.brightness}%</dd>
      </div>
      <div>
        <dt>Link color</dt>
        <dd data-saved-link-color>{savedPreferences.linkColor}</dd>
      </div>
    </dl>
  </section>
</main>
