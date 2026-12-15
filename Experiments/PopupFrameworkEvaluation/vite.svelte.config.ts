import { svelte } from '@sveltejs/vite-plugin-svelte';
import { defineConfig } from 'vite';
import { popupConfig } from './vite.shared';

export default defineConfig(popupConfig('svelte', [svelte()]));
