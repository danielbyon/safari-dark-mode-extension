import { fireEvent, screen, waitFor } from '@testing-library/dom';
import userEvent from '@testing-library/user-event';
import { afterEach, expect, it } from 'vitest';
import type { PopupFixture } from '../src/shared/fixture';
import { makeFixture } from './fixtures';

type RenderPopup = (fixture: PopupFixture) => void;

export function definePopupCases(
  renderPopup: RenderPopup,
  cleanup: () => void,
) {
  afterEach(cleanup);

  async function waitUntilReady() {
    const main = screen.getByRole('main');
    await waitFor(() =>
      expect(main).toHaveAttribute('data-evaluation-ready', 'true'),
    );
    return main;
  }

  it('loads the matched controls, native preview, and saved values', async () => {
    renderPopup(makeFixture());

    const main = await waitUntilReady();
    expect(main.getAttribute('data-evaluation-ready-at-ms')).not.toBe('');
    expect(
      Number(main.getAttribute('data-evaluation-ready-at-ms')),
    ).toBeGreaterThanOrEqual(0);
    expect(
      screen.getByRole('checkbox', { name: 'Enable dark mode' }),
    ).toBeChecked();
    expect(screen.getByRole('combobox', { name: 'Theme' })).toHaveValue(
      'adaptive',
    );
    expect(screen.getByRole('combobox', { name: 'Save scope' })).toHaveValue(
      'website',
    );
    expect(screen.getByRole('slider', { name: 'Brightness' })).toHaveValue(
      '75',
    );
    expect(screen.getByLabelText('Link color')).toHaveValue('#2458a6');
    expect(screen.getByRole('img', { name: /Adaptive theme/ })).toHaveAttribute(
      'data-theme',
      'adaptive',
    );
    expect(document.querySelector('[data-saved-theme]')).toHaveTextContent(
      'Adaptive',
    );
    expect(document.querySelector('[data-saved-link-color]')).toHaveTextContent(
      '#2458a6',
    );
  });

  it('previews edited values before save and shows them after save', async () => {
    const user = userEvent.setup();
    renderPopup(makeFixture());

    await waitUntilReady();
    const preview = screen.getByRole('img', { name: /Adaptive theme/ });
    expect(preview).toHaveAttribute('data-enabled', 'true');
    expect(document.querySelector('[data-saved-enabled]')).toHaveTextContent(
      'On',
    );

    await user.click(
      screen.getByRole('checkbox', { name: 'Enable dark mode' }),
    );
    await waitFor(() =>
      expect(preview).toHaveAttribute('data-enabled', 'false'),
    );
    expect(document.querySelector('[data-saved-enabled]')).toHaveTextContent(
      'On',
    );

    await user.selectOptions(
      screen.getByRole('combobox', { name: 'Theme' }),
      'dark',
    );
    await user.selectOptions(
      screen.getByRole('combobox', { name: 'Save scope' }),
      'default',
    );

    const brightness = screen.getByRole('slider', { name: 'Brightness' });
    expect(brightness).toHaveAttribute('min', '25');
    fireEvent.input(brightness, { target: { value: '100' } });
    fireEvent.input(screen.getByLabelText('Link color'), {
      target: { value: '#ff6600' },
    });

    await waitFor(() => {
      expect(
        screen.getByRole('img', {
          name: /Dark theme, 100% brightness, Default/,
        }),
      ).toHaveAttribute('data-brightness', '100');
      expect(document.querySelector('[data-preview-link]')).toHaveAttribute(
        'fill',
        '#ff6600',
      );
    });
    expect(document.querySelector('[data-saved-theme]')).toHaveTextContent(
      'Adaptive',
    );
    expect(document.querySelector('[data-saved-scope]')).toHaveTextContent(
      'This website',
    );
    expect(document.querySelector('[data-saved-brightness]')).toHaveTextContent(
      '75%',
    );
    expect(document.querySelector('[data-saved-link-color]')).toHaveTextContent(
      '#2458a6',
    );

    await user.click(screen.getByRole('button', { name: 'Save preferences' }));

    expect(
      await screen.findByRole('status', { name: 'Preference status' }),
    ).toHaveTextContent('Preferences saved for Default.');
    expect(document.querySelector('[data-saved-enabled]')).toHaveTextContent(
      'Off',
    );
    expect(document.querySelector('[data-saved-theme]')).toHaveTextContent(
      'Dark',
    );
    expect(document.querySelector('[data-saved-scope]')).toHaveTextContent(
      'Default',
    );
    expect(document.querySelector('[data-saved-brightness]')).toHaveTextContent(
      '100%',
    );
    expect(document.querySelector('[data-saved-link-color]')).toHaveTextContent(
      '#ff6600',
    );
  });

  it('clears the saved status after the next edit', async () => {
    const user = userEvent.setup();
    renderPopup(makeFixture());

    await waitUntilReady();
    await user.click(screen.getByRole('button', { name: 'Save preferences' }));
    expect(
      await screen.findByRole('status', { name: 'Preference status' }),
    ).toHaveTextContent('Preferences saved for This website.');

    await user.selectOptions(
      screen.getByRole('combobox', { name: 'Theme' }),
      'dark',
    );

    expect(
      screen.queryByRole('status', { name: 'Preference status' }),
    ).not.toBeInTheDocument();
    expect(document.querySelector('[data-saved-theme]')).toHaveTextContent(
      'Adaptive',
    );
    expect(screen.getByRole('img', { name: /Dark theme/ })).toBeInTheDocument();
  });

  it('keeps controls disabled and the ready marker false while loading', () => {
    renderPopup(makeFixture({ load: 'pending' }));

    expect(
      screen.getByRole('status', { name: 'Preference status' }),
    ).toHaveTextContent('Loading preferences…');
    expect(screen.getByRole('main')).toHaveAttribute(
      'data-evaluation-ready',
      'false',
    );
    expect(screen.getByRole('checkbox')).toBeDisabled();
    expect(screen.getByRole('combobox', { name: 'Theme' })).toBeDisabled();
    expect(screen.getByRole('combobox', { name: 'Save scope' })).toBeDisabled();
    expect(screen.getByRole('slider', { name: 'Brightness' })).toBeDisabled();
    expect(screen.getByLabelText('Link color')).toBeDisabled();
    expect(screen.getByRole('button')).toBeDisabled();
  });

  it('announces load failure without marking controls ready', async () => {
    renderPopup(makeFixture({ load: 'error' }));

    expect(await screen.findByRole('alert')).toHaveTextContent(
      'Could not load preferences.',
    );
    expect(screen.getByRole('main')).toHaveAttribute(
      'data-evaluation-ready',
      'false',
    );
  });

  it('keeps the prior saved values when the async save fixture fails', async () => {
    const user = userEvent.setup();
    renderPopup(makeFixture({ save: 'error' }));

    await waitUntilReady();
    await user.selectOptions(
      screen.getByRole('combobox', { name: 'Theme' }),
      'dark',
    );
    await user.click(screen.getByRole('button', { name: 'Save preferences' }));

    expect(await screen.findByRole('alert')).toHaveTextContent(
      'Could not save preferences.',
    );
    expect(document.querySelector('[data-saved-theme]')).toHaveTextContent(
      'Adaptive',
    );
  });

  it('disables controls while the async save is in progress', async () => {
    const user = userEvent.setup();
    renderPopup(makeFixture({ delayMs: 80 }));

    const save = await screen.findByRole('button', {
      name: 'Save preferences',
    });
    await waitFor(() => expect(save).toBeEnabled());
    await user.click(save);

    expect(
      screen.getByRole('status', { name: 'Preference status' }),
    ).toHaveTextContent('Saving preferences…');
    expect(screen.getByRole('checkbox')).toBeDisabled();
    expect(screen.getByRole('combobox', { name: 'Theme' })).toBeDisabled();
    expect(screen.getByRole('combobox', { name: 'Save scope' })).toBeDisabled();
    expect(screen.getByRole('slider', { name: 'Brightness' })).toBeDisabled();
    expect(screen.getByLabelText('Link color')).toBeDisabled();
    expect(save).toBeDisabled();
    await waitFor(() =>
      expect(
        screen.getByRole('status', { name: 'Preference status' }),
      ).toHaveTextContent('Preferences saved for This website.'),
    );
  });

  it('keeps native controls in document order for keyboard focus', async () => {
    const user = userEvent.setup();
    renderPopup(makeFixture());

    await waitUntilReady();

    const checkbox = screen.getByRole('checkbox', {
      name: 'Enable dark mode',
    });
    const theme = screen.getByRole('combobox', { name: 'Theme' });
    const scope = screen.getByRole('combobox', { name: 'Save scope' });
    const brightness = screen.getByRole('slider', { name: 'Brightness' });
    const linkColor = screen.getByLabelText('Link color');
    const save = screen.getByRole('button', { name: 'Save preferences' });

    await user.tab();
    expect(checkbox).toHaveFocus();
    await user.tab();
    expect(theme).toHaveFocus();
    await user.tab();
    expect(scope).toHaveFocus();
    await user.tab();
    expect(brightness).toHaveFocus();
    await user.tab();
    expect(linkColor).toHaveFocus();
    await user.tab();
    expect(save).toHaveFocus();
  });
}
