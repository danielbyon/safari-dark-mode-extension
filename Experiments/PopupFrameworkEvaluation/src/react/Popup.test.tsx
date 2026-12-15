import { cleanup, render } from '@testing-library/react';
import { definePopupCases } from '../../tests/popup-cases';
import { Popup } from './Popup';

definePopupCases((fixture) => {
  render(<Popup fixture={fixture} />);
}, cleanup);
