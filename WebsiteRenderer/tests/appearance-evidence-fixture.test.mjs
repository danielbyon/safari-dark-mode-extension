import assert from "node:assert/strict";
import test from "node:test";
import {readFileSync} from "node:fs";
import {JSDOM} from "jsdom";

const fixtureURL = new URL("./fixtures/appearance-evidence.html", import.meta.url);

test("dimming measurement regions have black mattes for strict 50 percent pixel comparisons", () => {
    const document = new JSDOM(readFileSync(fixtureURL, "utf8")).window.document;
    for (const [regionID, matteID, matteHeight, regionHeight] of [
        ["semantic-image", "semantic-image-matte", "100px", "96px"],
        ["semantic-background", "semantic-background-matte", "74px", "70px"],
    ]) {
        const region = document.querySelector(`#${regionID}`);
        const matte = region?.parentElement;

        assert.ok(matte, `${regionID} must have a backing element`);
        assert.equal(matte.id, matteID);
        const matteStyle = document.defaultView.getComputedStyle(matte);
        const regionStyle = document.defaultView.getComputedStyle(region);
        assert.equal(matteStyle.backgroundColor, "rgb(0, 0, 0)");
        assert.equal(matteStyle.width, "264px");
        assert.equal(matteStyle.height, matteHeight);
        assert.equal(matteStyle.padding, "2px");
        assert.equal(regionStyle.width, "260px");
        assert.equal(regionStyle.height, regionHeight);
    }
});
