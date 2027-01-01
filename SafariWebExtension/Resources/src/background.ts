import {routeDocuments, type Browser} from "./browser-authority.ts";
import type {Evaluate} from "./committed-appearance.ts";
import {createNativeAccessReader, createPopupWriter, readPauseEverywhereValue} from "./native-messages.ts";
import { createPauseEverywhereReader, type NativeMessagingRuntime } from "./native-messages.js";
import {createTemporaryActivationStore} from "./popup-session.ts";

const runtime = (globalThis as typeof globalThis & {
  browser?: { runtime?: NativeMessagingRuntime };
}).browser?.runtime;
const pauseReader = runtime ? createPauseEverywhereReader(runtime, () => globalThis.crypto.randomUUID()) : undefined;

if (runtime && pauseReader) {
  const readback = pauseReader();
  Object.defineProperty(globalThis, "SafariPauseEverywhere", {
    value: Object.freeze({ readback, read:pauseReader }),
    configurable: false,
    writable: false,
  });
}

const host = globalThis as typeof globalThis & {browser?:Browser; PreferenceResolver?:{evaluate:Evaluate}};
const browser = host.browser;
if (browser?.runtime.onConnect && browser.permissions && browser.tabs && host.PreferenceResolver) {
    const temporary = createTemporaryActivationStore(browser.storage?.session,browser.tabs);
    const nativeAccessReader = createNativeAccessReader(browser.runtime, () => globalThis.crypto.randomUUID());
    routeDocuments(browser, host.PreferenceResolver.evaluate, nativeAccessReader,
        temporary, createPopupWriter(browser.runtime), () => readPauseEverywhereValue(pauseReader));
}
