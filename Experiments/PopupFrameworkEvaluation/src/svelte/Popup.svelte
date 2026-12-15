<script lang="ts">
  import { onMount } from 'svelte';
  import {
    defaultPreferences,
    loadPreferences,
    savePreferences,
  } from '../shared/fixture';
  import type {
    Appearance,
    PopupFixture,
    Preferences,
  } from '../shared/fixture';

  type LoadState = 'loading' | 'ready' | 'error';
  type SaveState = 'idle' | 'saving' | 'saved' | 'error';
  type Props = {
    fixture: PopupFixture;
  };

  let { fixture }: Props = $props();
  let preferences = $state<Preferences>({ ...defaultPreferences });
  let loadState = $state<LoadState>('loading');
  let saveState = $state<SaveState>('idle');

  onMount(() => {
    let active = true;

    void loadPreferences(fixture).then(
      (loadedPreferences) => {
        if (active) {
          preferences = loadedPreferences;
          loadState = 'ready';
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

  async function handleSubmit(event: SubmitEvent) {
    event.preventDefault();

    if (loadState !== 'ready' || saveState === 'saving') {
      return;
    }

    saveState = 'saving';

    try {
      await savePreferences(fixture, preferences);
      saveState = 'saved';
    } catch {
      saveState = 'error';
    }
  }

  let disabled = $derived(
    loadState !== 'ready' || saveState === 'saving',
  );
  let statusMessage = $derived(
    loadState === 'loading'
      ? 'Loading preferences…'
      : saveState === 'saving'
        ? 'Saving preferences…'
        : saveState === 'saved'
          ? 'Preferences saved.'
          : '',
  );
  let errorMessage = $derived(
    loadState === 'error'
      ? 'Could not load preferences.'
      : saveState === 'error'
        ? 'Could not save preferences.'
        : '',
  );
</script>

<main class="popup" aria-labelledby="title">
  <h1 id="title">Dark Mode Preferences</h1>
  <p id="description">
    Choose how the extension handles site appearance.
  </p>
  <form class="controls" aria-describedby="description" onsubmit={handleSubmit}>
    <div class="control">
      <label class="toggle" for="enabled">
        <input
          id="enabled"
          name="enabled"
          type="checkbox"
          bind:checked={preferences.enabled}
          {disabled}
        />
        Enable dark mode
      </label>
    </div>
    <div class="control">
      <label for="appearance">Site appearance</label>
      <select
        id="appearance"
        name="appearance"
        bind:value={preferences.appearance}
        {disabled}
      >
        <option value="system">Follow Safari</option>
        <option value="light">Light</option>
        <option value="dark">Dark</option>
      </select>
    </div>
    <button type="submit" {disabled}>Save preferences</button>
  </form>
  {#if statusMessage}
    <p role="status" aria-live="polite" aria-atomic="true">
      {statusMessage}
    </p>
  {/if}
  {#if errorMessage}
    <p role="alert">{errorMessage}</p>
  {/if}
</main>
