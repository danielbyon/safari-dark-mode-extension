export type Appearance = 'system' | 'light' | 'dark';
export type LoadOutcome = 'ready' | 'error' | 'pending';
export type SaveOutcome = 'success' | 'error';

export type Preferences = {
  enabled: boolean;
  appearance: Appearance;
};

export type PopupFixture = {
  load: LoadOutcome;
  save: SaveOutcome;
  delayMs: number;
};

export const defaultPreferences: Preferences = {
  enabled: true,
  appearance: 'system',
};

export function readFixture(search: string): PopupFixture {
  const parameters = new URLSearchParams(search);
  const load = parameters.get('load');
  const save = parameters.get('save');

  return {
    load: load === 'error' || load === 'pending' ? load : 'ready',
    save: save === 'error' ? 'error' : 'success',
    delayMs: parameters.get('delay') === 'slow' ? 1200 : 40,
  };
}

export async function loadPreferences(
  fixture: PopupFixture,
): Promise<Preferences> {
  if (fixture.load === 'pending') {
    return new Promise<Preferences>(() => undefined);
  }

  await wait(fixture.delayMs);

  if (fixture.load === 'error') {
    throw new Error('Preference fixture load failed.');
  }

  return { ...defaultPreferences };
}

export async function savePreferences(
  fixture: PopupFixture,
  preferences: Preferences,
): Promise<void> {
  void preferences;
  await wait(fixture.delayMs);

  if (fixture.save === 'error') {
    throw new Error('Preference fixture save failed.');
  }
}

function wait(delayMs: number): Promise<void> {
  return new Promise((resolve) => {
    window.setTimeout(resolve, delayMs);
  });
}
