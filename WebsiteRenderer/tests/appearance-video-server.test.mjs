import assert from "node:assert/strict";
import test from "node:test";
import {readFileSync} from "node:fs";
import {startAppearanceVideoServer} from "../scripts/appearance-video-server.mjs";

test("serves only the checked-in appearance video with correct range responses", async (context) => {
    const video = readFileSync(new URL("./fixtures/appearance-evidence-video.mp4", import.meta.url));
    const server = await startAppearanceVideoServer();
    context.after(() => server.close());

    const fixtureHTML = readFileSync(new URL("./fixtures/appearance-evidence.html", import.meta.url), "utf8");
    const fixture = await globalThis.fetch(server.fixtureURL);
    assert.equal(fixture.status, 200);
    assert.equal(fixture.headers.get("content-type"), "text/html; charset=utf-8");
    const servedHTML = await fixture.text();
    assert.equal(
        servedHTML,
        fixtureHTML.replace("__ISSUE15_VIDEO_SOURCE__", server.url),
    );
    assert.match(fixtureHTML, /media-src 'self'/);

    const full = await globalThis.fetch(server.url);
    assert.equal(full.status, 200);
    assert.equal(full.headers.get("content-type"), "video/mp4");
    assert.deepEqual(Buffer.from(await full.arrayBuffer()), video);

    const range = await globalThis.fetch(server.url, {headers: {Range: "bytes=0-15"}});
    assert.equal(range.status, 206);
    assert.equal(range.headers.get("content-range"), `bytes 0-15/${video.length}`);
    assert.deepEqual(Buffer.from(await range.arrayBuffer()), video.subarray(0, 16));

    const suffix = await globalThis.fetch(server.url, {headers: {Range: "bytes=-8"}});
    assert.equal(suffix.status, 206);
    assert.deepEqual(Buffer.from(await suffix.arrayBuffer()), video.subarray(-8));

    const invalidRange = await globalThis.fetch(server.url, {headers: {Range: `bytes=${video.length}-`}});
    assert.equal(invalidRange.status, 416);

    const head = await globalThis.fetch(server.url, {method: "HEAD", headers: {Range: "bytes=0-15"}});
    assert.equal(head.status, 200);
    assert.equal(head.headers.get("content-length"), String(video.length));
    assert.equal(head.headers.get("content-range"), null);
    assert.equal((await head.arrayBuffer()).byteLength, 0);

    const otherPath = await globalThis.fetch(new URL("/other", server.url));
    assert.equal(otherPath.status, 404);

    const unsupportedMethod = await globalThis.fetch(server.url, {method: "POST"});
    assert.equal(unsupportedMethod.status, 405);

    assert.deepEqual(server.requests.map(({method, path, status}) => ({method, path, status})), [
        {method: "GET", path: "/appearance-evidence.html", status: 200},
        {method: "GET", path: "/appearance-evidence-video.mp4", status: 200},
        {method: "GET", path: "/appearance-evidence-video.mp4", status: 206},
        {method: "GET", path: "/appearance-evidence-video.mp4", status: 206},
        {method: "GET", path: "/appearance-evidence-video.mp4", status: 416},
        {method: "HEAD", path: "/appearance-evidence-video.mp4", status: 200},
        {method: "GET", path: "/other", status: 404},
        {method: "POST", path: "/appearance-evidence-video.mp4", status: 405},
    ]);
});
