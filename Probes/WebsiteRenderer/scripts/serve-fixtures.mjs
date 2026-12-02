import {createServer} from "node:http";
import {readFile} from "node:fs/promises";
import path from "node:path";
import {setTimeout as wait} from "node:timers/promises";
import {fileURLToPath} from "node:url";

const fixtureRoot = fileURLToPath(new URL("../fixtures/", import.meta.url));
const requestedPort = Number(process.env.WEBSITE_RENDERER_FIXTURE_PORT ?? 4173);
const addresses = ["127.0.0.1", "::1"];
const strictScriptCsp = "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self'; base-uri 'none'; form-action 'self'";
const comparisonCsp = strictScriptCsp + "; media-src 'self'; frame-src 'self'; connect-src 'self'";
const frameCsp = comparisonCsp.replace("style-src 'self' 'unsafe-inline'", "style-src 'self' 'unsafe-inline' http://localhost:4173")
    .replace("frame-src 'self'", "frame-src 'self' http://localhost:4173")
    .replace("connect-src 'self'", "connect-src 'self' http://localhost:4173");

if (!Number.isInteger(requestedPort) || requestedPort < 0 || requestedPort > 65535) {
    throw new Error("Fixture server port must be between 0 and 65535.");
}

const routes = new Map([
    ["/fixture.html", ["fixture.html", "text/html; charset=utf-8"]],
    ["/control.html", ["fixture.html", "text/html; charset=utf-8"]],
    ["/fixture-csp.html", ["fixture-csp.html", "text/html; charset=utf-8", {"Content-Security-Policy": strictScriptCsp}]],
    ["/preview-fixture.html", ["preview-fixture.html", "text/html; charset=utf-8", {"Content-Security-Policy": strictScriptCsp}]],
    ["/fixture.css", ["fixture.css", "text/css; charset=utf-8"]],
    ["/fixture-latest.css", ["fixture-latest.css", "text/css; charset=utf-8"]],
    ["/fixture-controls.js", ["fixture-controls.js", "text/javascript; charset=utf-8"]],
    ["/native-dark-controls.js", ["native-dark-controls.js", "text/javascript; charset=utf-8"]],
    ["/comparison.css", ["comparison.css", "text/css; charset=utf-8"]],
    ["/comparison-alternate.css", ["comparison-alternate.css", "text/css; charset=utf-8"]],
    ["/comparison-native.css", ["comparison-native.css", "text/css; charset=utf-8"]],
    ["/comparison.js", ["comparison.js", "text/javascript; charset=utf-8"]],
    ["/comparison-photo.jpg", ["comparison-photo.jpg", "image/jpeg"]],
    ["/comparison-screenshot.png", ["comparison-screenshot.png", "image/png"]],
    ["/comparison-art.svg", ["comparison-art.svg", "image/svg+xml"]],
    ["/comparison-video.mp4", ["comparison-video.mp4", "video/mp4"]],
    ["/comparison-outer.css", ["comparison-outer.css", "text/css; charset=utf-8"]],
    ["/comparison-inner.css", ["comparison-inner.css", "text/css; charset=utf-8"]],
]);

function handleRequest(request, response) {
    const url = new URL(request.url ?? "/", "http://localhost");
    if (url.pathname === "/comparison-redirect.css" && (request.method === "GET" || request.method === "HEAD")) {
        response.writeHead(302, {Location: "http://localhost:4173/fixture-latest.css", "Cache-Control": "no-store"});
        response.end();
        return;
    }
    let route = routes.get(url.pathname);
    if (url.pathname === "/fixture.html") {
        const comparison = url.searchParams.get("comparison");
        if (comparison === "1") {
            route = ["comparison.html", "text/html; charset=utf-8", {"Content-Security-Policy": comparisonCsp}];
        } else if (comparison === "frames") {
            route = ["comparison-frames.html", "text/html; charset=utf-8", {"Content-Security-Policy": frameCsp}];
        } else if (comparison === "frame") {
            route = ["comparison-frame.html", "text/html; charset=utf-8", {"Content-Security-Policy": comparisonCsp}];
        }
    }
    if (!route || (request.method !== "GET" && request.method !== "HEAD")) {
        response.writeHead(route ? 405 : 404, {"Cache-Control": "no-store"});
        response.end();
        return;
    }

    const delayedSheet = url.pathname === "/comparison-alternate.css" && url.searchParams.get("delay") === "1";
    const cacheable = !delayedSheet && (route[0] === "comparison.html" || url.pathname.startsWith("/comparison-"));
    void readFile(path.join(fixtureRoot, route[0])).then(async (body) => {
        if (delayedSheet) await wait(1200);
        if (request.method === "GET" && route[1] === "video/mp4" && request.headers.range) {
            const match = /^bytes=(\d+)-(\d*)$/.exec(request.headers.range);
            const start = match ? Number(match[1]) : body.length;
            const end = match?.[2] ? Math.min(Number(match[2]), body.length - 1) : body.length - 1;
            if (start >= body.length || end < start) {
                response.writeHead(416, {"Content-Range": "bytes */" + body.length});
                response.end();
                return;
            }
            response.writeHead(206, {
                "Accept-Ranges": "bytes",
                "Cache-Control": "private, max-age=60",
                "Content-Type": route[1],
                "Content-Range": `bytes ${start}-${end}/${body.length}`,
                "Content-Length": end - start + 1,
            });
            response.end(body.subarray(start, end + 1));
            return;
        }
        response.writeHead(200, {
            "Cache-Control": cacheable ? "private, max-age=60" : "no-store",
            "Content-Type": route[1],
            "X-Content-Type-Options": "nosniff",
            ...(route[2] ?? {}),
            ...(url.pathname === "/comparison-inner.css" && url.searchParams.get("cors") === "1" ?
                {"Access-Control-Allow-Origin": "http://localhost:4173"} : {}),
        });
        response.end(request.method === "HEAD" ? undefined : body);
    }).catch(() => {
        response.writeHead(500, {"Cache-Control": "no-store"});
        response.end();
    });
}

const servers = addresses.map(() => createServer(handleRequest));

function listen(server, address, port) {
    return new Promise((resolve, reject) => {
        server.once("error", reject);
        server.listen(port, address, resolve);
    });
}

async function startServers() {
    try {
        await listen(servers[0], addresses[0], requestedPort);
        const address = servers[0].address();
        if (!address || typeof address === "string") {
            throw new Error("Could not read the fixture server's listening port.");
        }
        await Promise.all(servers.slice(1).map((server, index) => listen(server, addresses[index + 1], address.port)));
        return address.port;
    } catch (error) {
        stopServers();
        throw error;
    }
}

const port = await startServers();

console.log("Fixture: http://localhost:" + port + "/fixture.html");
console.log("Control: http://127.0.0.1:" + port + "/control.html");
console.log("Press Ctrl+C to stop the loopback-only server.");

function stopServers() {
    for (const server of servers) {
        server.close();
    }
}

process.once("SIGINT", stopServers);
process.once("SIGTERM", stopServers);
