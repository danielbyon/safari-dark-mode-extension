import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { startAppearanceVideoServer } from './appearance-video-server.mjs';
import { runWithCandidateFailureLog } from './appearance-evidence-runner.mjs';

const packageDirectory = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const repositoryDirectory = path.resolve(packageDirectory, '..');
const candidate = run('git', ['rev-parse', 'HEAD'], repositoryDirectory).trim();
const workingTree = run('git', ['status', '--porcelain', '--untracked-files=all'], repositoryDirectory).trim();
if (workingTree) throw new Error('Appearance captures require a clean committed candidate');
const hostDirectory = path.join(packageDirectory, '.build', 'appearance-evidence-host', candidate);
const applicationBundle = path.join(hostDirectory, 'AppearanceEvidence.app');
const contentsDirectory = path.join(applicationBundle, 'Contents');
const executableDirectory = path.join(contentsDirectory, 'MacOS');
const executable = path.join(executableDirectory, 'AppearanceEvidence');
const outputDirectory = path.join(packageDirectory, '.build', 'appearance-evidence', candidate);

mkdirSync(executableDirectory, { recursive: true });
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

const videoServer = await startAppearanceVideoServer();
const runLog = path.join(outputDirectory, 'run.log');
let result;
try {
  writeFileSync(path.join(contentsDirectory, 'Info.plist'), makeInfoPlist(videoServer.url, videoServer.fixtureURL));
  result = await runWithCandidateFailureLog(async () => {
    await launchApplication();
    if (!existsSync(runLog)) {
      throw new Error('The app-bundle host exited without writing its completion log; inspect macOS DiagnosticReports for a process failure.');
    }
    return readFileSync(runLog, 'utf8');
  }, outputDirectory, candidate);
} finally {
  try {
    await videoServer.close();
  } finally {
    mkdirSync(outputDirectory, { recursive: true });
    writeFileSync(
      path.join(outputDirectory, 'video-requests.json'),
      `${JSON.stringify(videoServer.requests, null, 2)}\n`,
    );
  }
}
process.stdout.write(result);
process.stdout.write(`Evidence: ${outputDirectory}\n`);
if (!result.startsWith('result=PASS\n')) process.exitCode = 1;

function makeInfoPlist(videoURL, fixtureURL) {
  const escapedPath = escapeXML(process.env.PATH ?? '');
  const escapedVideoURL = escapeXML(videoURL);
  const escapedFixtureURL = escapeXML(fixtureURL);
  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>AppearanceEvidence</string>
  <key>CFBundleIdentifier</key><string>org.danielbyon.AppearanceEvidence</string>
  <key>CFBundleName</key><string>AppearanceEvidence</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSEnvironment</key><dict><key>PATH</key><string>${escapedPath}</string></dict>
  <key>AppearanceEvidenceVideoURL</key><string>${escapedVideoURL}</string>
  <key>AppearanceEvidenceFixtureURL</key><string>${escapedFixtureURL}</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
`;
}

function launchApplication() {
  return new Promise((resolve, reject) => {
    const child = spawn('/usr/bin/open', [
      '-n',
      '-W',
      '-a',
      applicationBundle,
    ], {
      cwd: repositoryDirectory,
      env: process.env,
      stdio: 'inherit',
    });
    child.once('error', reject);
    child.once('exit', (code, signal) => {
      if (code === 0) resolve();
      else reject(new Error(`/usr/bin/open failed with status ${code ?? signal}`));
    });
  });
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
