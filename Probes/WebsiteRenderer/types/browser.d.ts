interface ProbeTab {
    id?: number;
}

interface ProbeTheme {
    brightness: number;
    contrast: number;
    sepia: number;
}

type ProbeMessageResponse =
    | {ok: true; enabled: boolean}
    | {ok: false; error: string};

interface ProbeRenderer {
    enable(theme: Partial<ProbeTheme>, fixes?: {invert: string[]}): void;
    disable(): void;
    isEnabled(): boolean;
    refreshCSSOMProbeStyle(source: HTMLStyleElement): void;
}

declare const browser: {
    runtime: {
        onMessage: {
            addListener(
                listener: (
                    message: unknown,
                    sender: unknown,
                    sendResponse: (response: ProbeMessageResponse) => void
                ) => undefined
            ): void;
        };
    };
    tabs: {
        query(query: {active: boolean; currentWindow: boolean}): Promise<ProbeTab[]>;
        sendMessage(tabId: number, message: unknown): Promise<unknown>;
    };
};

declare var DarkReader: ProbeRenderer;

declare var activateProbePreview: () => ProbeMessageResponse;
