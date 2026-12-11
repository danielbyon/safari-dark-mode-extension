import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const packageDirectory = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const repositoryDirectory = path.resolve(packageDirectory, '..');
const candidate = run('git', ['rev-parse', 'HEAD'], repositoryDirectory).trim();
const workingTree = run('git', ['status', '--porcelain', '--untracked-files=all'], repositoryDirectory).trim();
if (workingTree) throw new Error('Appearance captures require a clean committed candidate');
const previousApplication = captureFrontmostApplication();
const hostDirectory = path.join(packageDirectory, '.build', 'appearance-evidence-host', candidate);
const applicationBundle = path.join(hostDirectory, 'AppearanceEvidence.app');
const contentsDirectory = path.join(applicationBundle, 'Contents');
const executableDirectory = path.join(contentsDirectory, 'MacOS');
const executable = path.join(executableDirectory, 'AppearanceEvidence');
const outputDirectory = path.join(packageDirectory, '.build', 'appearance-evidence', candidate);

mkdirSync(executableDirectory, { recursive: true });
writeFileSync(path.join(contentsDirectory, 'Info.plist'), makeInfoPlist());
run('swiftc', [
  '-parse-as-library',
  path.join(packageDirectory, 'scripts', 'appearance-evidence.swift'),
  '-o',
  executable,
], repositoryDirectory, true);

if (existsSync(outputDirectory)) {
  const timestamp = new Date().toISOString().replaceAll(':', '-');
  renameSync(outputDirectory, `${outputDirectory}.attempt-${timestamp}`);
}

run('/usr/bin/open', [
  '-n',
  '-W',
  '-a',
  applicationBundle,
  '--args',
  String(previousApplication.processIdentifier),
  previousApplication.bundleIdentifier,
], repositoryDirectory, true);

const runLog = path.join(outputDirectory, 'run.log');
if (!existsSync(runLog)) {
  throw new Error(`The appearance host exited without writing ${runLog}`);
}
const result = readFileSync(runLog, 'utf8');
process.stdout.write(result);
process.stdout.write(`Evidence: ${outputDirectory}\n`);
if (!result.startsWith('result=PASS\n')) process.exitCode = 1;

function captureFrontmostApplication() {
  const source = [
    'import AppKit',
    'guard let application = NSWorkspace.shared.frontmostApplication,',
    '      let bundleIdentifier = application.bundleIdentifier else { exit(1) }',
    'print("\\(application.processIdentifier)\\t\\(bundleIdentifier)")',
  ].join('\n');
  const output = run('swift', ['-e', source], repositoryDirectory).trim();
  const [processIdentifier, bundleIdentifier] = output.split('\t');
  const parsedIdentifier = Number(processIdentifier);
  if (!Number.isInteger(parsedIdentifier) || !bundleIdentifier) {
    throw new Error(`Could not identify the frontmost app before launching the renderer host: ${output}`);
  }
  return { processIdentifier: parsedIdentifier, bundleIdentifier };
}

function makeInfoPlist() {
  const escapedPath = escapeXML(process.env.PATH ?? '');
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>AppearanceEvidence</string>
  <key>CFBundleIdentifier</key><string>org.danielbyon.AppearanceEvidence</string>
  <key>CFBundleName</key><string>AppearanceEvidence</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSEnvironment</key><dict><key>PATH</key><string>${escapedPath}</string></dict>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
`;
}

function escapeXML(value) {
  return value.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
}

function run(command, arguments_, cwd, inheritOutput = false) {
  const result = spawnSync(command, arguments_, {
    cwd,
    env: process.env,
    encoding: 'utf8',
    stdio: inheritOutput ? 'inherit' : 'pipe',
  });
  if (result.error) throw result.error;
  if (result.status !== 0) {
    const details = inheritOutput ? '' : result.stderr || result.stdout;
    throw new Error(`${command} ${arguments_.join(' ')} failed with status ${result.status}${details ? `:\n${details}` : ''}`);
  }
  return result.stdout ?? '';
}
