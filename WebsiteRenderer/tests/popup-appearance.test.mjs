import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import test from "node:test";
import {JSDOM} from "jsdom";
import {mountPopup} from "../../Experiments/PreferenceContracts/Web/Bridge/popup.ts";

const popupHTML = await readFile(
    new URL("../../Experiments/PreferenceContracts/Web/Bridge/popup.html", import.meta.url),
    "utf8",
);

function makeDocument(t) {
    const window = new JSDOM(popupHTML, {pretendToBeVisual: true}).window;
    t.after(() => window.close());
    return window.document;
}

function reply(revision, fields = {}) {
    return {worker: "worker", reply: {version: 1, revision, fields}};
}

test("popup exposes labeled appearance controls and preserves untouched out-of-range values", async (t) => {
    const document = makeDocument(t);
    const messages = [];
    const send = async (message) => {
        messages.push(message);
        if (message.action === "read") {
            return reply(12, {
                mode: "adaptive",
                background: "#202124",
                text: "#e8eaed",
                link: "#90bfff",
                brightness: 240,
                contrast: 80,
                saturation: 100,
                warmth: 0,
                imageDimming: 0,
            });
        }
        return {worker: "worker", reply: {version: 1, revision: 13, operationID: message.operationID}};
    };

    await mountPopup(document, send);

    for (const field of ["mode", "background", "text", "link", "brightness", "contrast", "saturation", "warmth", "imageDimming"]) {
        assert.ok(document.querySelector(`label[for="${field}"]`), `missing accessible label for ${field}`);
    }
    assert.equal(document.querySelector("#brightness").min, "0");
    assert.equal(document.querySelector("#brightness").max, "200");
    assert.equal(document.querySelector("#contrast").min, "0");
    assert.equal(document.querySelector("#contrast").max, "200");
    assert.equal(document.querySelector("#brightness").value, "200");

    const mode = document.querySelector("#mode");
    mode.value = "palette";
    mode.dispatchEvent(new document.defaultView.Event("input", {bubbles: true}));
    await document.querySelector("#write").onclick();

    assert.equal(messages[1].baseRevision, 12);
    assert.deepEqual(messages[1].target, {scope: {kind: "global"}, expected: "global"});
    assert.deepEqual(messages[1].edits, {mode: "palette"});
    assert.equal(document.querySelector("#result").getAttribute("role"), "status");
});

test("popup writes only changed numeric fields in one version-one edit", async (t) => {
    const document = makeDocument(t);
    const messages = [];
    const send = async (message) => {
        messages.push(message);
        if (message.action === "read") {
            return reply(21, {
                mode: "palette",
                background: "#102030",
                text: "#e0f4ff",
                link: "#62d2ed",
                brightness: 100,
                contrast: 100,
                saturation: 100,
                warmth: 0,
                imageDimming: 0,
            });
        }
        return {worker: "worker", reply: {version: 1, revision: 22, operationID: message.operationID}};
    };

    await mountPopup(document, send);
    const slider = document.querySelector("#brightness");
    slider.value = "150";
    slider.dispatchEvent(new document.defaultView.Event("input", {bubbles: true}));
    await document.querySelector("#write").onclick();

    assert.deepEqual(messages[1].edits, {brightness: 150});
    assert.equal(messages[1].action, "edit");
    assert.equal(messages[1].baseRevision, 21);
});
