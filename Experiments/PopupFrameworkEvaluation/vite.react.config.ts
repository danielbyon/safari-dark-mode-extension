import react from '@vitejs/plugin-react';
import { defineConfig } from 'vite';
import { popupConfig } from './vite.shared';

export default defineConfig(popupConfig('react', [react()]));
