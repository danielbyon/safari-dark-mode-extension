interface Response {
    worker: string;
    reply: {
        version: number;
        revision?: number;
        error?: string;
        operationID?: string;
        fields?: Record<string, string>;
    };
}
type Send = (message: unknown) => Promise<Response>;
declare const browser: { runtime: { sendMessage: Send } };

function element<T extends HTMLElement>(root: Document, selector: string): T {
    const value = root.querySelector<T>(selector);
    if (!value) throw new Error(`Missing control ${selector}`);
    return value;
}

/** A fresh popup reads the native revision before it can write the global background color. */
export function mountPopup(root: Document, send: Send): Promise<void> {
    const input = element<HTMLInputElement>(root, "#background");
    const read = element<HTMLButtonElement>(root, "#read");
    const write = element<HTMLButtonElement>(root, "#write");
    const output = element<HTMLElement>(root, "#result");
    let revision: number | undefined;
    let busy = false;

    async function request(operationID?: string): Promise<void> {
        if (busy) return;
        const message = operationID
            ? {
                  version: 1,
                  operationID,
                  baseRevision: revision,
                  action: "edit",
                  target: { scope: { kind: "global" }, expected: "global" },
                  edits: { background: input.value },
              }
            : { version: 1, action: "read" };
        busy = true;
        read.disabled = write.disabled = true;
        try {
            const response = await send(message);
            const reply = response.reply;
            if (
                reply.version !== 1 ||
                !Number.isSafeInteger(reply.revision) ||
                reply.error ||
                (operationID && reply.operationID !== operationID)
            )
                throw new Error(reply.error ?? "Unverified reply");
            revision = reply.revision;
            output.textContent = JSON.stringify(response, null, 2);
        } catch (error) {
            revision = undefined;
            output.textContent = String(error);
        } finally {
            busy = read.disabled = false;
            write.disabled = revision === undefined || !input.value.trim();
        }
    }

    read.onclick = () => request();
    input.oninput = () => {
        write.disabled = busy || revision === undefined || !input.value.trim();
    };
    write.onclick = () => request(crypto.randomUUID());
    return request();
}

if (typeof browser !== "undefined")
    void mountPopup(document, (message) => browser.runtime.sendMessage(message));
