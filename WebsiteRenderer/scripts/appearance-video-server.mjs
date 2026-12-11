import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const scriptsDirectory = path.dirname(fileURLToPath(import.meta.url));
const fixtureHTMLPath = path.resolve(scriptsDirectory, '../tests/fixtures/appearance-evidence.html');
const fixturePath = path.resolve(scriptsDirectory, '../tests/fixtures/appearance-evidence-video.mp4');
const fixtureResourcePath = '/appearance-evidence.html';
const resourcePath = '/appearance-evidence-video.mp4';
const videoSourceMarker = '__ISSUE15_VIDEO_SOURCE__';

/** Serves the checked-in page and MP4 on one loopback origin for the rendered evidence fixture. */
export async function startAppearanceVideoServer() {
  const fixtureHTML = readFileSync(fixtureHTMLPath, 'utf8');
  const markerRange = fixtureHTML.indexOf(videoSourceMarker);
  if (markerRange < 0 || fixtureHTML.indexOf(videoSourceMarker, markerRange + videoSourceMarker.length) >= 0) {
    throw new Error('Appearance fixture must contain exactly one video source marker');
  }
  const video = readFileSync(fixturePath);
  const requests = [];
  let origin;
  const server = createServer((request, response) => {
    const remoteAddress = request.socket.remoteAddress;
    const record = {
      method: request.method ?? 'GET',
      path: request.url ?? '',
      range: request.headers.range ?? null,
      remoteAddress: remoteAddress ?? null,
      status: null,
    };
    requests.push(record);
    response.once('finish', () => { record.status = response.statusCode; });
    if (remoteAddress !== '127.0.0.1' && remoteAddress !== '::ffff:127.0.0.1') {
      response.writeHead(403, { 'content-length': '0' }).end();
      return;
    }
    const method = request.method ?? 'GET';
    if (method !== 'GET' && method !== 'HEAD') {
      response.writeHead(405, { allow: 'GET, HEAD', 'content-length': '0' }).end();
      return;
    }

    if (request.url === fixtureResourcePath) {
      const body = Buffer.from(fixtureHTML.replace(videoSourceMarker, `${origin}${resourcePath}`), 'utf8');
      response.writeHead(200, {
        'cache-control': 'no-store',
        'content-length': String(body.length),
        'content-type': 'text/html; charset=utf-8',
        'x-content-type-options': 'nosniff',
      });
      response.end(method === 'HEAD' ? undefined : body);
      return;
    }
    if (request.url !== resourcePath) {
      response.writeHead(404, { 'content-length': '0' }).end();
      return;
    }

    const rangeHeader = method === 'GET' ? request.headers.range : undefined;
    const range = byteRange(rangeHeader, video.length);
    if (range === null) {
      response.writeHead(416, {
        'accept-ranges': 'bytes',
        'content-length': '0',
        'content-range': `bytes */${video.length}`,
      }).end();
      return;
    }

    const partial = method === 'GET' && rangeHeader !== undefined;
    const headers = {
      'accept-ranges': 'bytes',
      'cache-control': 'no-store',
      'content-length': String(range.end - range.start + 1),
      'content-type': 'video/mp4',
      'x-content-type-options': 'nosniff',
    };
    if (partial) headers['content-range'] = `bytes ${range.start}-${range.end}/${video.length}`;
    response.writeHead(partial ? 206 : 200, headers);
    if (method === 'HEAD') {
      response.end();
      return;
    }
    response.end(video.subarray(range.start, range.end + 1));
  });

  try {
    await new Promise((resolve, reject) => {
      const fail = (error) => reject(error);
      server.once('error', fail);
      server.listen(0, '127.0.0.1', () => {
        server.off('error', fail);
        resolve();
      });
    });
  } catch (error) {
    await new Promise((resolve) => {
      try {
        server.close(() => resolve());
      } catch {
        resolve();
      }
    });
    throw error;
  }

  const address = server.address();
  if (!address || typeof address === 'string') {
    throw new Error('Appearance video fixture server did not receive a TCP address');
  }
  origin = `http://127.0.0.1:${address.port}`;
  const fixtureURL = `${origin}${fixtureResourcePath}`;
  const url = `${origin}${resourcePath}`;
  let closePromise;
  return {
    url,
    fixtureURL,
    get requests() {
      return requests.map((request) => ({...request}));
    },
    close() {
      closePromise ??= new Promise((resolve, reject) => {
        server.close((error) => error ? reject(error) : resolve());
      });
      return closePromise;
    },
  };
}

function byteRange(header, length) {
  if (header === undefined) return { start: 0, end: length - 1 };
  if (typeof header !== 'string' || header.includes(',')) return null;
  const match = /^bytes=(\d*)-(\d*)$/.exec(header);
  if (!match) return null;

  if (match[1] === '') {
    const suffixLength = Number(match[2]);
    if (!Number.isSafeInteger(suffixLength) || suffixLength <= 0) return null;
    return { start: Math.max(0, length - suffixLength), end: length - 1 };
  }

  const start = Number(match[1]);
  const requestedEnd = match[2] === '' ? length - 1 : Number(match[2]);
  if (!Number.isSafeInteger(start) || !Number.isSafeInteger(requestedEnd) || start < 0 || start >= length || requestedEnd < start) {
    return null;
  }
  return { start, end: Math.min(requestedEnd, length - 1) };
}
