import {routeDocuments, type Browser} from "./browser-authority.ts";
import type {Evaluate} from "./committed-appearance.ts";
import {dispatch} from "./native-messages.ts";
import { createPauseEverywhereReader, type NativeMessagingRuntime } from "./native-messages.js";

const runtime = (globalThis as typeof globalThis & {
  browser?: { runtime?: NativeMessagingRuntime };
}).browser?.runtime;

if (runtime) {
  const read = createPauseEverywhereReader(runtime, () => globalThis.crypto.randomUUID());
  const readback = read();
  Object.defineProperty(globalThis, "SafariPauseEverywhere", {
    value: Object.freeze({ readback, read }),
    configurable: false,
    writable: false,
  });
}

const host = globalThis as typeof globalThis & {browser?:Browser; PreferenceResolver?:{evaluate:Evaluate}};
const browser = host.browser;
if (browser?.runtime.onConnect && browser.permissions && browser.tabs && host.PreferenceResolver) {
    routeDocuments(browser, host.PreferenceResolver.evaluate, async () => {
        // The current native access contract has no positive evidence variant.
        // A preference snapshot can never confer website rendering authority.
        const reply = await dispatch({version:1, requestID:crypto.randomUUID(), operation:"access"},
            message => browser.runtime.sendNativeMessage(browser.runtime.id, message));
        return {status:reply.error === "access-inactive" ? "inactive" : "unknown"};
    });
}
