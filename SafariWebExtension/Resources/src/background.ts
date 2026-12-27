import {routeDocuments, type Browser} from "./browser-authority.ts";
import type {Evaluate} from "./committed-appearance.ts";
import {dispatch} from "./native-messages.ts";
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
    routeDocuments(browser, host.PreferenceResolver.evaluate, async () => {
        // The current native access contract has no positive evidence variant.
        // A preference snapshot can never confer website rendering authority.
        const reply = await dispatch({version:1, requestID:crypto.randomUUID(), operation:"access"},
            message => browser.runtime.sendNativeMessage(browser.runtime.id, message));
        return {status:reply.error === "access-inactive" ? "inactive" : "unknown"};
    }, temporary, undefined, async () => {
        // Device pause status is useful on Safari's internal pages, where no site receiver can attach.
        const reply = pauseReader ? await pauseReader() : undefined;
        const snapshot = reply?.status === "success" && reply.snapshot !== null &&
            typeof reply.snapshot === "object" ? reply.snapshot as {fields?:Record<string,unknown>} : undefined;
        const paused = snapshot?.fields?.paused;
        return typeof paused === "boolean" ? paused : null;
    });
}
