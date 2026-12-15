import { readFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const packageRoot = dirname(dirname(fileURLToPath(import.meta.url)));
const inputPath = resolve(
  packageRoot,
  process.argv[2] ?? 'evidence/startup-times.csv',
);
const candidates = ['react', 'preact', 'svelte', 'reference'];
const order = [
  ['react', 'preact', 'svelte', 'reference'],
  ['preact', 'svelte', 'reference', 'react'],
  ['svelte', 'reference', 'react', 'preact'],
  ['reference', 'react', 'preact', 'svelte'],
  ['reference', 'svelte', 'preact', 'react'],
].flat();

const input = await readFile(inputPath, 'utf8');
const rows = input
  .trim()
  .split(/\r?\n/)
  .map((line) => line.split(',').map((field) => field.trim()));
if (rows.shift()?.join(',') !== 'sequence,candidate,ready_ms') {
  throw new Error('Expected CSV header: sequence,candidate,ready_ms');
}
if (rows.length !== order.length) {
  throw new Error(
    `Expected ${order.length} measurement rows, got ${rows.length}.`,
  );
}

const measurements = Object.fromEntries(candidates.map((name) => [name, []]));
rows.forEach(([sequence, candidate, value], index) => {
  const expectedSequence = String(index + 1);
  if (
    rows[index].length !== 3 ||
    sequence !== expectedSequence ||
    candidate !== order[index]
  ) {
    throw new Error(
      `Row ${index + 2} must be sequence ${expectedSequence}, ${order[index]}.`,
    );
  }

  const readyMs = Number(value);
  if (value === '' || !Number.isFinite(readyMs) || readyMs < 0) {
    throw new Error(`Row ${index + 2} has an invalid ready_ms value.`);
  }
  measurements[candidate].push(readyMs);
});

const median = (values) => {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 === 0
    ? (sorted[middle - 1] + sorted[middle]) / 2
    : sorted[middle];
};

console.log('candidate,samples,median_ms,min_ms,max_ms,range_ms');
for (const candidate of candidates) {
  const values = measurements[candidate];
  const minimum = Math.min(...values);
  const maximum = Math.max(...values);
  console.log(
    [
      candidate,
      values.length,
      median(values),
      minimum,
      maximum,
      maximum - minimum,
    ].join(','),
  );
}
