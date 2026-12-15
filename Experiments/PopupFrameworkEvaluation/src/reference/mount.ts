import type { Appearance, PopupFixture, Preferences } from '../shared/fixture';
import { loadPreferences, savePreferences } from '../shared/fixture';

type LoadState = 'loading' | 'ready' | 'error';
type SaveState = 'idle' | 'saving' | 'saved' | 'error';

export function mountReferencePopup(root: HTMLElement, fixture: PopupFixture) {
  const form = root.querySelector<HTMLFormElement>('form');
  const enabled = root.querySelector<HTMLInputElement>('#enabled');
  const appearance = root.querySelector<HTMLSelectElement>('#appearance');
  const saveButton = root.querySelector<HTMLButtonElement>(
    'button[type="submit"]',
  );
  const status = root.querySelector<HTMLElement>('#status');
  const error = root.querySelector<HTMLElement>('#error');

  if (!form || !enabled || !appearance || !saveButton || !status || !error) {
    throw new Error('The HTML reference control set is incomplete.');
  }

  let loadState: LoadState = 'loading';
  let saveState: SaveState = 'idle';

  const setDisabled = (disabled: boolean) => {
    enabled.disabled = disabled;
    appearance.disabled = disabled;
    saveButton.disabled = disabled;
  };

  const setStatus = (message: string) => {
    status.textContent = message;
    status.hidden = message.length === 0;
  };

  const setError = (message: string) => {
    error.textContent = message;
    error.hidden = message.length === 0;
  };

  void loadPreferences(fixture).then(
    (preferences) => {
      enabled.checked = preferences.enabled;
      appearance.value = preferences.appearance;
      loadState = 'ready';
      setDisabled(false);
      setStatus('');
    },
    () => {
      loadState = 'error';
      setDisabled(true);
      setStatus('');
      setError('Could not load preferences.');
    },
  );

  form.addEventListener('submit', (event) => {
    event.preventDefault();

    if (loadState !== 'ready' || saveState === 'saving') {
      return;
    }

    saveState = 'saving';
    setDisabled(true);
    setStatus('Saving preferences…');
    setError('');

    const preferences: Preferences = {
      enabled: enabled.checked,
      appearance: appearance.value as Appearance,
    };

    void savePreferences(fixture, preferences).then(
      () => {
        saveState = 'saved';
        setDisabled(false);
        setStatus('Preferences saved.');
      },
      () => {
        saveState = 'error';
        setDisabled(false);
        setStatus('');
        setError('Could not save preferences.');
      },
    );
  });
}
