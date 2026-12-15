import type { PopupFixture } from '../src/shared/fixture';

export function makeFixture(
  overrides: Partial<PopupFixture> = {},
): PopupFixture {
  return {
    load: 'ready',
    save: 'success',
    delayMs: 1,
    ...overrides,
  };
}
