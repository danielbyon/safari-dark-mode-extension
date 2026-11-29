import assert from "node:assert/strict";
import { setImmediate } from "node:timers/promises";

// Model the ordinary registration reply independently of document-port delivery.
// Tests can deliver a bound message or supply raw wire fields to exercise rejection.
export function documentPortFixture(onPost) {
    const links = [];
    function connect({name}) {
        assert.match(name, /^probe-document:[0-9a-f]{32}$/);
        const challenge = (links.length + 1).toString(16).padStart(32, "0");
        let messageHandler, disconnectHandler, authority;
        const link = {
            challenge,
            get authority() { return authority; },
            register({registration, connection}) {
                assert.match(registration, /^[0-9a-f]{32}$/);
                if (name !== `probe-document:${connection}`) return undefined;
                authority = {registration, connection, instance: "test"};
                return {type: "registered", challenge, ...authority};
            },
            raw(message) { messageHandler(message); },
            deliver(message) { assert.ok(authority); messageHandler({...message, ...authority}); },
            disconnect() { disconnectHandler(); },
        };
        links.push(link);
        const port = {
            onMessage: {addListener(fn) { messageHandler = fn; }},
            onDisconnect: {addListener(fn) { disconnectHandler = fn; }},
            postMessage(message) {
                assert.ok(authority, "document port output before registration");
                for (const [field, value] of Object.entries(authority)) assert.equal(message[field], value);
                onPost(message, link);
            },
            disconnect: link.disconnect,
        };
        queueMicrotask(() => link.raw({type: "challenge", connection: name.slice("probe-document:".length), challenge}));
        return port;
    }
    async function register(request) {
        assert.equal(request.type, "register-document");
        return links.find(link => link.challenge === request.challenge)?.register(request);
    }
    return {
        connect, register, links, settle: setImmediate,
        deliver(message) { links.at(-1).deliver(message); },
    };
}
