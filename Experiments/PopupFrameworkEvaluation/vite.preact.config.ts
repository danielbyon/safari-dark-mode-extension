import preact from '@preact/preset-vite';
import { defineConfig } from 'vite';
import { popupConfig } from './vite.shared';

export default defineConfig(popupConfig('preact', [preact()]));
