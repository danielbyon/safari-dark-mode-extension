import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const packageRoot = dirname(dirname(fileURLToPath(import.meta.url)));
const candidate = process.argv[2];
const candidates = ['react', 'preact', 'svelte', 'reference'];

if (!candidates.includes(candidate)) {
  throw new Error('Choose react, preact, svelte, or reference.');
}

const parameters = new URLSearchParams();

for (const argument of process.argv.slice(3)) {
  const [key, value] = argument.replace(/^--/, '').split('=');

  if (key === 'load' && ['ready', 'pending', 'error'].includes(value)) {
    parameters.set('load', value);
  } else if (key === 'save' && ['success', 'error'].includes(value)) {
    parameters.set('save', value);
  } else if (key === 'delay' && value === 'slow') {
    parameters.set('delay', value);
  } else {
    throw new Error('Unsupported fixture option: ' + argument);
  }
}

const outputDirectory = resolve(packageRoot, 'dist', candidate);
const templatePath = resolve(
  packageRoot,
  'host',
  'manifests',
  candidate + '.json',
);
const manifest = JSON.parse(await readFile(templatePath, 'utf8'));
const query = parameters.toString();
manifest.action.default_popup = 'index.html' + (query ? '?' + query : '');

await mkdir(outputDirectory, { recursive: true });
await writeFile(
  resolve(outputDirectory, 'manifest.json'),
  JSON.stringify(manifest, null, 2) + '\n',
);
