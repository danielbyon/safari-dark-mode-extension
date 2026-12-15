import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    environment: 'jsdom',
    include: ['src/reference/**/*.test.ts'],
    setupFiles: ['./tests/setup.ts'],
  },
});
