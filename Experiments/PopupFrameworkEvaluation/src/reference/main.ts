import { readFixture } from '../shared/fixture';
import controlsMarkup from './controls.html?raw';
import { mountReferencePopup } from './mount';
import '../shared/popup.css';

const root = document.getElementById('root');

if (!root) {
  throw new Error('The HTML reference popup root is missing.');
}

root.innerHTML = controlsMarkup;
mountReferencePopup(root, readFixture(window.location.search));
