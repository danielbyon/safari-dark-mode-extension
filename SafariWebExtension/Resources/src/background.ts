// This module exposes the shared contract to the later native-handler integration without
// installing a listener or choosing a native application identity here.
import { dispatch, validateMessage } from "./native-messages.js";

Object.defineProperty(globalThis, "SafariPreferenceMessages", {
  value: Object.freeze({ dispatch, validateMessage }),
  configurable: false,
  writable: false,
});
