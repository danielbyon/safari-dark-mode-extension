import type { FormEvent } from 'react';
import { useEffect, useState } from 'react';
import type { Appearance, PopupFixture, Preferences } from '../shared/fixture';
import {
  defaultPreferences,
  loadPreferences,
  savePreferences,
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
  const [loadState, setLoadState] = useState<LoadState>('loading');
  const [saveState, setSaveState] = useState<SaveState>('idle');

  useEffect(() => {
    let active = true;

    void loadPreferences(fixture).then(
      (loadedPreferences) => {
        if (active) {
          setPreferences(loadedPreferences);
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

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();

    if (loadState !== 'ready' || saveState === 'saving') {
      return;
    }

    setSaveState('saving');

    try {
      await savePreferences(fixture, preferences);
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
          ? 'Preferences saved.'
          : '';
  const errorMessage =
    loadState === 'error'
      ? 'Could not load preferences.'
      : saveState === 'error'
        ? 'Could not save preferences.'
        : '';

  return (
    <main className="popup" aria-labelledby="title">
      <h1 id="title">Dark Mode Preferences</h1>
      <p id="description">Choose how the extension handles site appearance.</p>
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
              onChange={(event) => {
                const enabled = event.currentTarget.checked;
                setPreferences((current) => ({
                  ...current,
                  enabled,
                }));
              }}
            />
            Enable dark mode
          </label>
        </div>
        <div className="control">
          <label htmlFor="appearance">Site appearance</label>
          <select
            id="appearance"
            name="appearance"
            value={preferences.appearance}
            disabled={disabled}
            onChange={(event) => {
              const appearance = event.currentTarget.value as Appearance;
              setPreferences((current) => ({
                ...current,
                appearance,
              }));
            }}
          >
            <option value="system">Follow Safari</option>
            <option value="light">Light</option>
            <option value="dark">Dark</option>
          </select>
        </div>
        <button type="submit" disabled={disabled}>
          Save preferences
        </button>
      </form>
      {statusMessage && (
        <p role="status" aria-live="polite" aria-atomic="true">
          {statusMessage}
        </p>
      )}
      {errorMessage && <p role="alert">{errorMessage}</p>}
    </main>
  );
}
