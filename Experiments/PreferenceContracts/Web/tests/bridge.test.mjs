import assert from "node:assert/strict";
import test from "node:test";
import { controlListener } from "../Bridge/background.ts";
import { mountPopup } from "../Bridge/popup.ts";

const popup = "safari-web-extension://fixture/popup.html";
const sender = { id: "fixture", url: popup };
const message = { version: 1, action: "read" };

test("each new background reads through the native transport on its first popup request", async () => {
    let revision = 3;
    const read = async () => ({ version: 1, revision });
    const first = controlListener("old-worker", "fixture", popup, read);
    const fresh = controlListener("new-worker", "fixture", popup, read);
    assert.deepEqual(await first(message, sender), {
        worker: "old-worker",
        reply: { version: 1, revision: 3 },
    });
    revision = 4;
    assert.deepEqual(await fresh(message, sender), {
        worker: "new-worker",
        reply: { version: 1, revision: 4 },
    });
    for (const bad of [
        { ...sender, tab: { id: 1 } },
        { ...sender, url: "https://example.com" },
        { ...sender, id: "other" },
    ]) {
        assert.equal(await fresh(message, bad), undefined);
    }
});

test("the control popup reads before writing and displays the identified worker and native reply", async () => {
    const elements = Object.fromEntries(
        ["#background", "#read", "#write", "#result"].map((key) => [key, { value: "" }]),
    );
    const root = { querySelector: (key) => elements[key] };
    const sent = [];
    let fail = false;
    await mountPopup(root, async (message) => {
        sent.push(message);
        return {
            worker: "worker",
            reply: fail
                ? { version: 1, error: "staleFields" }
                : { version: 1, revision: sent.length, operationID: message.operationID },
        };
    });
    assert.deepEqual(sent, [{ version: 1, action: "read" }]);
    assert.equal(elements["#write"].disabled, true);
    elements["#background"].value = "#b8394f";
    elements["#background"].oninput();
    assert.equal(elements["#write"].disabled, false);
    await elements["#write"].onclick();
    assert.deepEqual(sent[1].target, { scope: { kind: "global" }, expected: "global" });
    assert.equal(sent[1].baseRevision, 1);
    assert.deepEqual(sent[1].edits, { background: "#b8394f" });
    assert.equal(JSON.parse(elements["#result"].textContent).reply.operationID, sent[1].operationID);
    fail = true;
    await elements["#write"].onclick();
    assert.match(elements["#result"].textContent, /staleFields/);
    assert.equal(elements["#write"].disabled, true);
    fail = false;
    await elements["#read"].onclick();
    assert.equal(elements["#write"].disabled, false);
    assert.throws(() => mountPopup({ querySelector: () => null }, () => assert.fail()), /Missing control/);
});

test("the packaged popup changes background and retains the native link field", async () => {
    const elements = Object.fromEntries(
        ["#link", "#background", "#read", "#write", "#result"].map((key) => [key, { value: "" }]),
    );
    const root = { querySelector: (key) => elements[key] };
    const sent = [];
    const fields = { link: "issue5-control-a-link", background: "#202124" };
    await mountPopup(root, async (message) => {
        sent.push(message);
        if (message.action === "edit") fields.background = message.edits.background;
        return {
            worker: "worker",
            reply: {
                version: 1,
                revision: message.action === "edit" ? 8 : 7,
                ...(message.operationID ? { operationID: message.operationID } : {}),
                fields: { ...fields },
            },
        };
    });
    assert.deepEqual(JSON.parse(elements["#result"].textContent).reply.fields, {
        link: "issue5-control-a-link",
        background: "#202124",
    });
    elements["#background"].value = "#b8394f";
    elements["#background"].oninput();
    assert.equal(elements["#write"].disabled, false);
    await elements["#write"].onclick();
    assert.deepEqual(sent[1].edits, { background: "#b8394f" });
    assert.equal(sent[1].baseRevision, 7);
    assert.deepEqual(JSON.parse(elements["#result"].textContent).reply.fields, {
        link: "issue5-control-a-link",
        background: "#b8394f",
    });
});
