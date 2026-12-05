interface Sender {
    id?: string;
    url?: string;
    tab?: unknown;
}
type Forward = (message: unknown) => Promise<unknown>;

/** Only the packaged control popup can forward requests. Every read reaches the native handler. */
export function controlListener(worker: string, extension: string, popup: string, forward: Forward) {
    return async (message: unknown, sender: Sender) => {
        if (sender.id !== extension || sender.url !== popup || sender.tab != null) return undefined;
        return { worker, reply: await forward(message) };
    };
}

declare const browser: {
    runtime: {
        id: string;
        getURL(path: string): string;
        sendNativeMessage(application: string, message: unknown): Promise<unknown>;
        onMessage: { addListener(listener: ReturnType<typeof controlListener>): void };
    };
};

if (typeof browser !== "undefined") {
    const runtime = browser.runtime;
    runtime.onMessage.addListener(
        controlListener(crypto.randomUUID(), runtime.id, runtime.getURL("popup.html"), (message) =>
            runtime.sendNativeMessage("com.danielbyon.PreferenceContractsStudy", message),
        ),
    );
}
