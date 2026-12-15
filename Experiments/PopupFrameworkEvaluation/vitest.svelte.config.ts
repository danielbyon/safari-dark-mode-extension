import { svelte } from '@sveltejs/vite-plugin-svelte';
import { svelteTesting } from '@testing-library/svelte/vite';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  plugins: [svelte(), svelteTesting({ autoCleanup: false })],
  test: {
    environment: 'jsdom',
    include: ['src/svelte/**/*.test.ts'],
    setupFiles: ['./tests/setup.ts'],
  },
});
