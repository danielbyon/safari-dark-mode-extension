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
