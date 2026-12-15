import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import type { PluginOption, UserConfig } from 'vite';

const packageRoot = dirname(fileURLToPath(import.meta.url));

export function popupConfig(
  candidate: 'react' | 'preact' | 'svelte' | 'reference',
  plugins: PluginOption[] = [],
): UserConfig {
  return {
    root: resolve(packageRoot, 'src', candidate),
    base: './',
    plugins,
    build: {
      target: ['safari17', 'ios17'],
      cssTarget: ['safari17', 'ios17'],
      outDir: resolve(packageRoot, 'dist', candidate),
      emptyOutDir: true,
    },
  };
}
