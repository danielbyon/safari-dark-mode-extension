import { createRoot } from 'react-dom/client';
import { readFixture } from '../shared/fixture';
import { Popup } from './Popup';
import '../shared/popup.css';

const root = document.getElementById('root');

if (!root) {
  throw new Error('The React popup root is missing.');
}

createRoot(root).render(
  <Popup fixture={readFixture(window.location.search)} />,
);
