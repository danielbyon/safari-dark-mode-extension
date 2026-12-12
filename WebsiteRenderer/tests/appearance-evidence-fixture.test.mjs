import assert from "node:assert/strict";
import test from "node:test";
import {readFileSync} from "node:fs";
import {JSDOM} from "jsdom";

const fixtureURL = new URL("./fixtures/appearance-evidence.html", import.meta.url);

test("dimming measurement regions have decorative image mattes for strict pixel comparisons", () => {
    const document = new JSDOM(readFileSync(fixtureURL, "utf8")).window.document;
    for (const [regionID, matteID, matteHeight, regionHeight] of [
        ["semantic-image", "semantic-image-matte", "100px", "96px"],
        ["semantic-background", "semantic-background-matte", "74px", "70px"],
    ]) {
        const region = document.querySelector(`#${regionID}`);
        const frame = region?.closest(".dimming-frame");

        assert.ok(frame, `${regionID} must have a backing element`);
        assert.equal(frame.id, matteID);
        const matte = frame.querySelector("img.dimming-matte");
        assert.ok(matte, `${regionID} must have an image backing`);
        assert.equal(matte.alt, "");
        assert.equal(matte.getAttribute("aria-hidden"), "true");
        const frameStyle = document.defaultView.getComputedStyle(frame);
        const matteStyle = document.defaultView.getComputedStyle(matte);
        const regionStyle = document.defaultView.getComputedStyle(region);
        assert.equal(frameStyle.width, "264px");
        assert.equal(frameStyle.height, matteHeight);
        assert.equal(matteStyle.position, "absolute");
        assert.equal(matteStyle.inset, "0px");
        assert.equal(matteStyle.width, "100%");
        assert.equal(matteStyle.height, "100%");
        assert.equal(regionStyle.width, "260px");
        assert.equal(regionStyle.height, regionHeight);
    }
});
