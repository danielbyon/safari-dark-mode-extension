import { cleanup, render } from '@testing-library/svelte';
import { definePopupCases } from '../../tests/popup-cases';
import Popup from './Popup.svelte';

definePopupCases((fixture) => {
  render(Popup, { props: { fixture } });
}, cleanup);
