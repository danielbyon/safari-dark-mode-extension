import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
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

function popupElements() {
    const fields = [
        "#mode", "#background", "#text", "#link", "#brightness", "#contrast", "#saturation", "#warmth", "#imageDimming",
        "#brightness-value", "#contrast-value", "#saturation-value", "#warmth-value", "#imageDimming-value",
        "#read", "#write", "#result",
    ];
    const elements = Object.fromEntries(
        fields.map((key) => [key, { value: "", disabled: false, setAttribute() {} }]),
    );
    elements["#mode"].value = "adaptive";
    elements["#background"].value = "#202124";
    elements["#text"].value = "#e8eaed";
    elements["#link"].value = "#90bfff";
    for (const field of ["brightness", "contrast", "saturation"]) elements[`#${field}`].value = "100";
    for (const field of ["warmth", "imageDimming"]) elements[`#${field}`].value = "0";
    return elements;
}

test("the popup loads the saved global background before enabling a write", async () => {
    const elements = popupElements();
    const sent = [];
    await mountPopup({ querySelector: (key) => elements[key] }, async (message) => {
        sent.push(message);
        return {
            worker: "worker",
            reply: { version: 1, revision: 7, fields: { background: "#112233" } },
        };
    });

    assert.deepEqual(sent, [{ version: 1, action: "read" }]);
    assert.equal(elements["#background"].value, "#112233");
    assert.equal(elements["#write"].disabled, true);
    assert.match(elements["#result"].textContent, /loaded saved global background/i);
});

test("a refreshed read preserves dirty fields edited while the read is in flight", async () => {
    const elements = popupElements();
    let reads = 0;
    let finishRefresh;
    await mountPopup({querySelector: (key) => elements[key]}, async () => {
        reads += 1;
        if (reads === 1) {
            return {
                worker: "worker",
                reply: {version: 1, revision: 7, fields: {background: "#112233"}},
            };
        }
        return new Promise((resolve) => { finishRefresh = resolve; });
    });

    const refresh = elements["#read"].onclick();
    elements["#background"].value = "#b8394f";
    elements["#background"].oninput();
    finishRefresh({
        worker: "worker",
        reply: {version: 1, revision: 8, fields: {background: "#334455"}},
    });
    await refresh;

    assert.equal(elements["#background"].value, "#b8394f");
    assert.equal(elements["#write"].disabled, false);
    assert.match(elements["#result"].textContent, /unsaved edits were kept/i);
});

test("an out-of-range saved slider value stays recoverable and is not mistaken for its clamp", async () => {
    const elements = popupElements();
    const sent = [];
    await mountPopup({ querySelector: (key) => elements[key] }, async (message) => {
        sent.push(message);
        return {
            worker: "worker",
            reply: {
                version: 1,
                revision: message.action === "edit" ? 8 : 7,
                ...(message.operationID ? {operationID: message.operationID} : {}),
                fields: {brightness: message.action === "edit" ? message.edits.brightness : 250},
            },
        };
    });

    assert.equal(elements["#brightness"].value, "200");
    assert.equal(elements["#brightness-value"].value, "Saved 250%; slider shows 200%");
    assert.match(elements["#result"].textContent, /fallback: brightness/i);
    assert.equal(elements["#write"].disabled, true);

    elements["#brightness"].oninput();
    assert.equal(elements["#write"].disabled, false);
    await elements["#write"].onclick();
    assert.deepEqual(sent[1].edits, {brightness: 200});
});

test("the popup keeps edits made after a write request was sent", async () => {
    const elements = popupElements();
    const sent = [];
    let finishWrite;
    await mountPopup({querySelector: (key) => elements[key]}, async (message) => {
        sent.push(message);
        if (message.action !== "edit") {
            return {worker: "worker", reply: {version: 1, revision: 7, fields: {brightness: 100}}};
        }
        if (sent.length === 2) {
            return new Promise((resolve) => { finishWrite = resolve; });
        }
        return {
            worker: "worker",
            reply: {
                version: 1,
                revision: 9,
                operationID: message.operationID,
                fields: {brightness: message.edits.brightness},
            },
        };
    });

    elements["#brightness"].value = "110";
    elements["#brightness"].oninput();
    const firstWrite = elements["#write"].onclick();
    elements["#brightness"].value = "120";
    elements["#brightness"].oninput();
    finishWrite({
        worker: "worker",
        reply: {version: 1, revision: 8, operationID: sent[1].operationID, fields: {brightness: 110}},
    });
    await firstWrite;

    assert.equal(elements["#brightness"].value, "120");
    assert.equal(elements["#write"].disabled, false);
    assert.match(elements["#result"].textContent, /newer edits are not saved/i);
    await elements["#write"].onclick();
    assert.deepEqual(sent[2].edits, {brightness: 120});
    assert.equal(elements["#write"].disabled, true);
});

test("the popup writes only global background with its read revision and announces success", async () => {
    const elements = popupElements();
    const sent = [];
    await mountPopup({ querySelector: (key) => elements[key] }, async (message) => {
        sent.push(message);
        const background = message.action === "edit" ? message.edits.background : "#112233";
        return {
            worker: "worker",
            reply: {
                version: 1,
                revision: message.action === "edit" ? 8 : 7,
                ...(message.operationID ? { operationID: message.operationID } : {}),
                fields: { background },
            },
        };
    });

    elements["#background"].value = "#b8394f";
    elements["#background"].oninput();
    assert.equal(elements["#write"].disabled, false);
    await elements["#write"].onclick();

    assert.equal(sent[1].baseRevision, 7);
    assert.equal(sent[1].action, "edit");
    assert.match(sent[1].operationID, /^[0-9a-f-]{36}$/i);
    assert.deepEqual(sent[1].target, { scope: { kind: "global" }, expected: "global" });
    assert.deepEqual(sent[1].edits, { background: "#b8394f" });
    assert.equal(elements["#result"].textContent, "Global background saved.");
    assert.equal(elements["#write"].disabled, true);
});

test("a reread after a failed save preserves the draft while refreshing its revision", async () => {
    const elements = popupElements();
    const sent = [];
    let reads = 0;
    let writes = 0;
    await mountPopup({querySelector: (key) => elements[key]}, async (message) => {
        sent.push(message);
        if (message.action === "read") {
            reads += 1;
            return {
                worker: "worker",
                reply: {
                    version: 1,
                    revision: reads === 1 ? 7 : 8,
                    fields: {background: reads === 1 ? "#112233" : "#334455"},
                },
            };
        }
        writes += 1;
        return writes === 1
            ? {worker: "worker", reply: {version: 1, error: "staleFields"}}
            : {
                  worker: "worker",
                  reply: {
                      version: 1,
                      revision: 9,
                      operationID: message.operationID,
                      fields: message.edits,
                  },
              };
    });

    elements["#background"].value = "#b8394f";
    elements["#background"].oninput();
    await elements["#write"].onclick();
    assert.equal(elements["#write"].disabled, true);

    await elements["#read"].onclick();

    assert.equal(elements["#background"].value, "#b8394f");
    assert.equal(elements["#write"].disabled, false);
    assert.match(elements["#result"].textContent, /unsaved edits were kept/i);
    await elements["#write"].onclick();
    assert.equal(sent[3].baseRevision, 8);
    assert.deepEqual(sent[3].edits, {background: "#b8394f"});
    assert.equal(elements["#write"].disabled, true);
});

test("a failed recovery read preserves edits while the revision is uncertain", async () => {
    const elements = popupElements();
    const sent = [];
    let reads = 0;
    await mountPopup({querySelector: (key) => elements[key]}, async (message) => {
        sent.push(message);
        if (message.action === "read") {
            reads += 1;
            if (reads === 2) return {worker: "worker", reply: {version: 1, error: "unavailable"}};
            return {
                worker: "worker",
                reply: {
                    version: 1,
                    revision: reads === 1 ? 7 : 8,
                    fields: {background: reads === 1 ? "#112233" : "#b8394f"},
                },
            };
        }
        return {worker: "worker", reply: {version: 1, error: "staleFields"}};
    });

    elements["#background"].value = "#b8394f";
    elements["#background"].oninput();
    await elements["#write"].onclick();
    elements["#background"].value = "#112233";
    elements["#background"].oninput();

    await elements["#read"].onclick();
    assert.equal(elements["#background"].value, "#112233");
    assert.equal(elements["#write"].disabled, true);

    await elements["#read"].onclick();

    assert.equal(elements["#background"].value, "#112233");
    assert.equal(elements["#write"].disabled, false);
    assert.match(elements["#result"].textContent, /unsaved edits were kept/i);
});

test("a recovery read that omits an attempted field keeps its draft writable", async () => {
    const elements = popupElements();
    const sent = [];
    let reads = 0;
    let writes = 0;
    await mountPopup({querySelector: (key) => elements[key]}, async (message) => {
        sent.push(message);
        if (message.action === "read") {
            reads += 1;
            return reads === 1
                ? {worker: "worker", reply: {version: 1, revision: 7, fields: {background: "#112233"}}}
                : {worker: "worker", reply: {version: 1, revision: 8, fields: {text: "#e8eaed"}}};
        }
        writes += 1;
        return writes === 1
            ? {worker: "worker", reply: {version: 1, error: "staleFields"}}
            : {
                  worker: "worker",
                  reply: {
                      version: 1,
                      revision: 9,
                      operationID: message.operationID,
                      fields: message.edits,
                  },
              };
    });

    elements["#background"].value = "#b8394f";
    elements["#background"].oninput();
    await elements["#write"].onclick();
    elements["#background"].value = "#112233";
    elements["#background"].oninput();
    await elements["#read"].onclick();

    assert.equal(elements["#background"].value, "#112233");
    assert.equal(elements["#write"].disabled, false);
    assert.match(elements["#result"].textContent, /unsaved edits were kept/i);
    await elements["#write"].onclick();
    assert.deepEqual(sent[3].edits, {background: "#112233"});
});

test("failed and stale replies are announced and require another read", async () => {
    const elements = popupElements();
    const sent = [];
    let reads = 0;
    let writes = 0;
    await mountPopup({ querySelector: (key) => elements[key] }, async (message) => {
        sent.push(message);
        if (message.action === "read") {
            reads += 1;
            return {
                worker: "worker",
                reply: { version: 1, revision: reads === 1 ? 7 : 8, fields: { background: reads === 1 ? "#112233" : "#334455" } },
            };
        }
        writes += 1;
        return writes === 1
            ? { worker: "worker", reply: { version: 1, error: "staleFields" } }
            : { worker: "worker", reply: { version: 1, revision: 9, operationID: "another-operation" } };
    });

    elements["#background"].value = "#b8394f";
    elements["#background"].oninput();
    await elements["#write"].onclick();
    assert.match(elements["#result"].textContent, /staleFields/);
    assert.equal(elements["#write"].disabled, true);

    await elements["#read"].onclick();
    assert.equal(elements["#background"].value, "#b8394f");
    assert.match(elements["#result"].textContent, /unsaved edits were kept/i);
    elements["#background"].value = "#445566";
    elements["#background"].oninput();
    await elements["#write"].onclick();
    assert.match(elements["#result"].textContent, /unverified reply/i);
    assert.equal(elements["#write"].disabled, true);
});

test("the popup markup labels its color control and announces status", () => {
    const html = readFileSync(new URL("../Bridge/popup.html", import.meta.url), "utf8");
    assert.match(html, /<label for="background">Background<\/label>/);
    assert.match(html, /<label class="slider-label" for="brightness">/);
    assert.match(html, /<input[^>]*id="background"[^>]*type="color"/);
    assert.match(html, /id="result"[^>]*role="status"[^>]*aria-live="polite"/);
});

test("mounting fails clearly when a required control is missing", () => {
    assert.throws(() => mountPopup({ querySelector: () => null }, () => assert.fail()), /Missing control/);
});
