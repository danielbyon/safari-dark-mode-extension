export type Theme = 'adaptive' | 'light' | 'dark';
export type SaveScope = 'website' | 'default';
export type LoadOutcome = 'ready' | 'error' | 'pending';
export type SaveOutcome = 'success' | 'error';

export type Preferences = {
  enabled: boolean;
  theme: Theme;
  scope: SaveScope;
  brightness: number;
  linkColor: string;
};

export type PopupFixture = {
  load: LoadOutcome;
  save: SaveOutcome;
  delayMs: number;
};

export const defaultPreferences: Preferences = {
  enabled: true,
  theme: 'adaptive',
  scope: 'website',
  brightness: 75,
  linkColor: '#2458a6',
};

export function themeLabel(theme: Theme): string {
  return theme === 'adaptive'
    ? 'Adaptive'
    : theme === 'light'
      ? 'Light'
      : 'Dark';
}

export function scopeLabel(scope: SaveScope): string {
  return scope === 'website' ? 'This website' : 'Default';
}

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
): Promise<Preferences> {
  await wait(fixture.delayMs);

  if (fixture.save === 'error') {
    throw new Error('Preference fixture save failed.');
  }

  return { ...preferences };
}

function wait(delayMs: number): Promise<void> {
  return new Promise((resolve) => {
    window.setTimeout(resolve, delayMs);
  });
}
