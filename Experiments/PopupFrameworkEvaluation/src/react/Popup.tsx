import type { FormEvent } from 'react';
import { useEffect, useLayoutEffect, useState } from 'react';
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

type PopupProps = {
  fixture: PopupFixture;
};

export function Popup({ fixture }: PopupProps) {
  const [preferences, setPreferences] = useState<Preferences>({
    ...defaultPreferences,
  });
  const [savedPreferences, setSavedPreferences] = useState<Preferences>({
    ...defaultPreferences,
  });
  const [loadState, setLoadState] = useState<LoadState>('loading');
  const [saveState, setSaveState] = useState<SaveState>('idle');
  const [readyAtMs, setReadyAtMs] = useState<string>('');

  useEffect(() => {
    let active = true;

    void loadPreferences(fixture).then(
      (loadedPreferences) => {
        if (active) {
          setPreferences(loadedPreferences);
          setSavedPreferences(loadedPreferences);
          setLoadState('ready');
        }
      },
      () => {
        if (active) {
          setLoadState('error');
        }
      },
    );

    return () => {
      active = false;
    };
  }, [fixture]);

  useLayoutEffect(() => {
    if (loadState === 'ready') {
      setReadyAtMs(performance.now().toFixed(1));
    }
  }, [loadState]);

  function updatePreference<Key extends keyof Preferences>(
    key: Key,
    value: Preferences[Key],
  ) {
    if (saveState === 'saving') {
      return;
    }

    setPreferences((current) => ({ ...current, [key]: value }));
    setSaveState('idle');
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();

    if (loadState !== 'ready' || saveState === 'saving') {
      return;
    }

    setSaveState('saving');

    try {
      const saved = await savePreferences(fixture, preferences);
      setSavedPreferences(saved);
      setSaveState('saved');
    } catch {
      setSaveState('error');
    }
  }

  const disabled = loadState !== 'ready' || saveState === 'saving';
  const statusMessage =
    loadState === 'loading'
      ? 'Loading preferences…'
      : saveState === 'saving'
        ? 'Saving preferences…'
        : saveState === 'saved'
          ? `Preferences saved for ${scopeLabel(savedPreferences.scope)}.`
          : '';
  const errorMessage =
    loadState === 'error'
      ? 'Could not load preferences.'
      : saveState === 'error'
        ? 'Could not save preferences.'
        : '';
  const previewLabel =
    `Sample page preview: ${themeLabel(preferences.theme)} theme, ` +
    `${preferences.brightness}% brightness, ${scopeLabel(preferences.scope)}.`;

  return (
    <main
      className="popup"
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
      <form
        className="controls"
        aria-describedby="description"
        onSubmit={handleSubmit}
      >
        <div className="control">
          <label className="toggle" htmlFor="enabled">
            <input
              id="enabled"
              name="enabled"
              type="checkbox"
              checked={preferences.enabled}
              disabled={disabled}
              onChange={(event) =>
                updatePreference('enabled', event.currentTarget.checked)
              }
            />
            Enable dark mode
          </label>
        </div>
        <div className="control">
          <label htmlFor="theme">Theme</label>
          <select
            id="theme"
            name="theme"
            value={preferences.theme}
            disabled={disabled}
            onChange={(event) =>
              updatePreference('theme', event.currentTarget.value as Theme)
            }
          >
            <option value="adaptive">Adaptive</option>
            <option value="light">Light</option>
            <option value="dark">Dark</option>
          </select>
        </div>
        <div className="control">
          <label htmlFor="scope">Save scope</label>
          <select
            id="scope"
            name="scope"
            value={preferences.scope}
            disabled={disabled}
            onChange={(event) =>
              updatePreference('scope', event.currentTarget.value as SaveScope)
            }
          >
            <option value="website">This website</option>
            <option value="default">Default</option>
          </select>
        </div>
        <div className="control">
          <label htmlFor="brightness">Brightness</label>
          <input
            id="brightness"
            name="brightness"
            type="range"
            min="25"
            max="100"
            step="5"
            value={preferences.brightness}
            disabled={disabled}
            aria-describedby="brightness-value"
            onInput={(event) =>
              updatePreference('brightness', Number(event.currentTarget.value))
            }
          />
          <output id="brightness-value" htmlFor="brightness">
            {preferences.brightness}%
          </output>
        </div>
        <div className="control">
          <label htmlFor="link-color">Link color</label>
          <input
            id="link-color"
            name="linkColor"
            type="color"
            value={preferences.linkColor}
            disabled={disabled}
            onInput={(event) =>
              updatePreference('linkColor', event.currentTarget.value)
            }
          />
        </div>
        <button type="submit" disabled={disabled}>
          Save preferences
        </button>
      </form>
      {statusMessage && (
        <p
          role="status"
          aria-label="Preference status"
          aria-live="polite"
          aria-atomic="true"
        >
          {statusMessage}
        </p>
      )}
      {errorMessage && <p role="alert">{errorMessage}</p>}
      <section className="preview" aria-labelledby="preview-title">
        <h2 id="preview-title">Live preview</h2>
        <p>Preview scope: {scopeLabel(preferences.scope)}</p>
        <svg
          className="preview-sample"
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
            <rect className="preview-background" width="320" height="120" />
            <text className="preview-copy" x="16" y="38">
              Sample page
            </text>
            <text className="preview-copy" x="16" y="68">
              Readable text sample
            </text>
            <text
              className="preview-link"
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
      <section className="saved-summary" aria-labelledby="saved-title">
        <h2 id="saved-title">Saved values</h2>
        <dl className="saved-values">
          <div>
            <dt>Enabled</dt>
            <dd data-saved-enabled>
              {savedPreferences.enabled ? 'On' : 'Off'}
            </dd>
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
  );
}
