import { makeFixture } from '../../tests/fixtures';
import { definePopupCases } from '../../tests/popup-cases';
import controlsMarkup from './controls.html?raw';
import { mountReferencePopup } from './mount';

function renderReference(fixture = makeFixture()) {
  const root = document.createElement('div');
  root.innerHTML = controlsMarkup;
  document.body.append(root);
  mountReferencePopup(root, fixture);
}

definePopupCases(renderReference, () => {
  document.body.innerHTML = '';
});
