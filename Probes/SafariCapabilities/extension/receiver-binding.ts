type Registration = {type: "register-document"; registration: string; connection: string; challenge: string};
type Hooks = {
    register(request: Registration): Promise<unknown>;
    post(message: object): void;
    onReady(): void;
    onFailure(): void;
    onForeign?(message: Record<string, unknown>): void;
};

function record(value: unknown): value is Record<string, unknown> {
    return typeof value === "object" && value !== null;
}

export function receiverToken(): string {
    return Array.from(crypto.getRandomValues(new Uint8Array(16)), byte => byte.toString(16).padStart(2, "0")).join("");
}

/** Registration lasts for the document's lifetime. Each reconnect reports the nonce
 * from its new port name so the worker can match the ordinary sender to that port. */
export function createReceiverBinding(registration: string, connection: string, hooks: Hooks) {
    let requestedChallenge: string | undefined;
    let instance: string | undefined;
    let closed = false;

    function close() {
        closed = true;
        instance = undefined;
    }
    function fail() {
        if (closed) return;
        close();
        hooks.onFailure();
    }
    function send(message: object): boolean {
        if (!instance) return false;
        try {
            hooks.post({...message, registration, connection, instance});
            return !closed;
        } catch { fail(); return false; }
    }
    async function register(challenge: string) {
        requestedChallenge = challenge;
        let reply: unknown;
        try {
            reply = await hooks.register({type: "register-document", registration, connection, challenge});
        } catch { /* An unavailable worker leaves the port unregistered. */ }
        if (closed) return;
        if (!record(reply) || reply.type !== "registered" || reply.registration !== registration ||
            reply.connection !== connection || reply.challenge !== challenge || typeof reply.instance !== "string" || !reply.instance) {
            // Release the failed port so focus, pageshow or visibility can reconnect.
            fail();
            return;
        }
        instance = reply.instance;
        if (send({type: "ready"})) hooks.onReady();
    }
    function accept(message: unknown): boolean {
        if (closed) return false;
        if (!record(message)) {
            fail();
            return false;
        }
        if (message.type === "challenge") {
            // Ignore copied challenges addressed to other ports. The worker issues
            // one challenge per port, so a different challenge for our nonce ends it.
            if (message.connection !== connection && typeof message.connection === "string" &&
                /^[a-f0-9]{32}$/.test(message.connection)) return false;
            if (message.connection !== connection || typeof message.challenge !== "string" || !message.challenge ||
                (requestedChallenge !== undefined && requestedChallenge !== message.challenge)) fail();
            else if (requestedChallenge === undefined) void register(message.challenge);
            return false;
        }
        // A different connection can belong to an older port of this same document.
        // An envelope naming this connection must agree on both remaining fields.
        if (message.connection !== connection &&
            ((typeof message.connection === "string" && /^[a-f0-9]{32}$/.test(message.connection)) ||
             (typeof message.registration === "string" && /^[a-f0-9]{16,128}$/.test(message.registration) &&
                message.registration !== registration))) {
            hooks.onForeign?.(message);
            return false;
        }
        if (!instance || message.connection !== connection || message.registration !== registration ||
            message.instance !== instance) {
            fail();
            return false;
        }
        return true;
    }
    return {connection, get ready() { return !!instance; }, accept, send, close};
}
