import { mount } from 'svelte';
import { readFixture } from '../shared/fixture';
import Popup from './Popup.svelte';
import '../shared/popup.css';

const root = document.getElementById('root');

if (!root) {
  throw new Error('The Svelte popup root is missing.');
}

mount(Popup, {
  target: root,
  props: {
    fixture: readFixture(window.location.search),
  },
});
