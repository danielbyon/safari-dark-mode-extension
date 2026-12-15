import { screen, waitFor } from '@testing-library/dom';
import userEvent from '@testing-library/user-event';
import { afterEach, expect, it } from 'vitest';
import { makeFixture } from '../../tests/fixtures';
import controlsMarkup from './controls.html?raw';
import { mountReferencePopup } from './mount';

afterEach(() => {
  document.body.innerHTML = '';
});

function renderReference(fixture = makeFixture()) {
  const root = document.createElement('div');
  root.innerHTML = controlsMarkup;
  document.body.append(root);
  mountReferencePopup(root, fixture);
}

it('provides the labeled native controls and saves the shared fixture', async () => {
  const user = userEvent.setup();
  renderReference();

  const checkbox = await screen.findByRole('checkbox', {
    name: 'Enable dark mode',
  });
  const appearance = screen.getByRole('combobox', {
    name: 'Site appearance',
  });
  const saveButton = screen.getByRole('button', {
    name: 'Save preferences',
  });

  await waitFor(() => expect(saveButton).toBeEnabled());
  expect(checkbox).toBeChecked();
  expect(appearance).toHaveValue('system');
  expect(saveButton).toBeEnabled();

  await user.click(checkbox);
  await user.selectOptions(appearance, 'dark');
  await user.click(saveButton);

  expect(await screen.findByRole('status')).toHaveTextContent(
    'Preferences saved.',
  );
});

it('keeps controls disabled while the load fixture is pending', () => {
  renderReference(makeFixture({ load: 'pending' }));

  expect(screen.getByRole('status')).toHaveTextContent('Loading preferences…');
  expect(screen.getByRole('checkbox')).toBeDisabled();
  expect(screen.getByRole('combobox')).toBeDisabled();
  expect(screen.getByRole('button')).toBeDisabled();
});

it('announces a load failure', async () => {
  renderReference(makeFixture({ load: 'error' }));

  expect(await screen.findByRole('alert')).toHaveTextContent(
    'Could not load preferences.',
  );
});

it('announces a save failure', async () => {
  const user = userEvent.setup();
  renderReference(makeFixture({ save: 'error' }));

  await user.click(
    await screen.findByRole('button', { name: 'Save preferences' }),
  );

  expect(await screen.findByRole('alert')).toHaveTextContent(
    'Could not save preferences.',
  );
});

it('keeps the native controls in document order for keyboard focus', async () => {
  const user = userEvent.setup();
  renderReference();

  const checkbox = await screen.findByRole('checkbox', {
    name: 'Enable dark mode',
  });
  const appearance = screen.getByRole('combobox', {
    name: 'Site appearance',
  });
  const saveButton = screen.getByRole('button', {
    name: 'Save preferences',
  });

  await user.tab();
  expect(checkbox).toHaveFocus();
  await user.tab();
  expect(appearance).toHaveFocus();
  await user.tab();
  expect(saveButton).toHaveFocus();
});
