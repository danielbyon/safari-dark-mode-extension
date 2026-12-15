/** @jsxImportSource preact */
import { render } from 'preact';
import { readFixture } from '../shared/fixture';
import { Popup } from './Popup';
import '../shared/popup.css';

const root = document.getElementById('root');

if (!root) {
  throw new Error('The Preact popup root is missing.');
}

render(<Popup fixture={readFixture(window.location.search)} />, root);
