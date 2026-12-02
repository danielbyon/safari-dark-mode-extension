import assert from "node:assert/strict";
import {spawn} from "node:child_process";
import {once} from "node:events";
import path from "node:path";
import test from "node:test";
import {fileURLToPath} from "node:url";

const packageRoot = fileURLToPath(new URL("../", import.meta.url));

test("serves both test fixtures and their strict script policy", async (t) => {
    const server = spawn(process.execPath, [path.join(packageRoot, "scripts/serve-fixtures.mjs")], {
        cwd: packageRoot,
        env: {
            ...process.env,
            WEBSITE_RENDERER_FIXTURE_PORT: "0",
        },
        stdio: ["ignore", "pipe", "pipe"],
    });
    let output = "";

    t.after(async () => {
        if (server.exitCode === null) {
            server.kill("SIGTERM");
            await once(server, "exit");
        }
    });

    const port = await new Promise((resolve, reject) => {
        const timeout = globalThis.setTimeout(() => reject(new Error("Fixture server did not start.")), 5000);
        server.stdout.on("data", (chunk) => {
            output += chunk.toString();
            const match = output.match(/Fixture: http:\/\/localhost:(\d+)/);
            if (match) {
                globalThis.clearTimeout(timeout);
                resolve(Number(match[1]));
            }
        });
        server.stderr.on("data", (chunk) => {
            output += chunk.toString();
        });
        server.once("error", reject);
        server.once("exit", (code) => reject(new Error(`Fixture server exited (${code}): ${output}`)));
    });

    assert.notEqual(port, 4173);
    const response = await globalThis.fetch(`http://127.0.0.1:${port}/fixture-csp.html`, {
        signal: globalThis.AbortSignal.timeout(3000),
    });

    assert.equal(response.status, 200);
    assert.equal(
        response.headers.get("content-security-policy"),
        "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self'; base-uri 'none'; form-action 'self'",
    );
    assert.match(await response.text(), /fixture-controls\.js/);

    const preview = await globalThis.fetch(`http://127.0.0.1:${port}/preview-fixture.html`, {
        signal: globalThis.AbortSignal.timeout(3000),
    });
    assert.equal(preview.status, 200);
    assert.equal(preview.headers.get("content-security-policy"), response.headers.get("content-security-policy"));
    const previewBody = await preview.text();
    assert.match(previewBody, /compatibility-fixture-mark/);
    assert.match(previewBody, /src="\/native-dark-controls\.js"/);

    const nativeDark = await globalThis.fetch(`http://127.0.0.1:${port}/native-dark-controls.js`, {
        signal: globalThis.AbortSignal.timeout(3000),
    });
    assert.equal(nativeDark.status, 200);
    assert.match(nativeDark.headers.get("content-type"), /^text\/javascript/);

    const controls = await globalThis.fetch(`http://127.0.0.1:${port}/fixture-controls.js`, {
        signal: globalThis.AbortSignal.timeout(3000),
    });
    assert.equal(controls.status, 200);

    const authoredStylesheet = await globalThis.fetch(`http://127.0.0.1:${port}/fixture-latest.css`, {
        signal: globalThis.AbortSignal.timeout(3000),
    });
    assert.equal(authoredStylesheet.status, 200);

    const comparison = await globalThis.fetch(`http://127.0.0.1:${port}/fixture.html?comparison=1`);
    assert.equal(comparison.status, 200);
    assert.equal(comparison.headers.get("content-security-policy"),
        response.headers.get("content-security-policy") + "; media-src 'self'; frame-src 'self'; connect-src 'self'");
    const comparisonBody = await comparison.text();
    assert.match(comparisonBody, /id="series-svg"/);
    assert.match(comparisonBody, /id="site-action"/);

    const ordinary = await globalThis.fetch(`http://127.0.0.1:${port}/fixture.html`);
    assert.doesNotMatch(await ordinary.text(), /id="site-action"/);

    const video = await globalThis.fetch(`http://127.0.0.1:${port}/comparison-video.mp4`, {
        headers: {Range: "bytes=0-15"},
    });
    assert.equal(video.status, 206);
    assert.match(video.headers.get("content-range"), /^bytes 0-15\//);
    assert.equal((await video.arrayBuffer()).byteLength, 16);
    const frames = await globalThis.fetch(`http://127.0.0.1:${port}/fixture.html?comparison=frames`);
    assert.match(await frames.text(), /src="http:\/\/localhost:4173\/fixture.html"/);
    const redirect = await globalThis.fetch(`http://127.0.0.1:${port}/comparison-redirect.css`, {redirect: "manual"});
    assert.equal(redirect.status, 302);
    assert.equal(redirect.headers.get("location"), "http://localhost:4173/fixture-latest.css");
    const cors = await globalThis.fetch(`http://127.0.0.1:${port}/comparison-inner.css?cors=1`);
    assert.equal(cors.headers.get("access-control-allow-origin"), "http://localhost:4173");
});
