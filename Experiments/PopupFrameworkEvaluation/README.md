# Popup framework evaluation

This isolated experiment compares React, Preact, and Svelte for a Safari toolbar popup. Each framework renders the same native checkbox, select, and button, uses the same asynchronous fixture, and has its own component-testing-library suite. A plain HTML page supplies a labeled browser-control baseline outside the three-framework comparison.

The evaluation does not choose a framework until the candidates and reference have been observed in an actual macOS Safari toolbar popup. Native Safari appearance and behavior are a required selection gate.

## Scope

All source, manifests, evidence, and build output belong to this directory. The manifests have no permissions, background worker, native messaging, or production identifiers. The fixtures keep state in memory and do not call the production extension, Swift persistence, or Xcode project.

The shared stylesheet controls only layout and declares support for light and dark color schemes. It does not replace control appearance, set an accent color, remove focus indicators, or use the CSS customizable-select treatment. The HTML reference has no reset stylesheet.

## Local commands

Run these commands from this directory with Node 26 or later:

~~~sh
npm ci
npm run check
~~~

The build writes separate, temporary Safari extension folders to dist/react, dist/preact, dist/svelte, and dist/reference. Each folder contains its own manifest and popup page. Build output is ignored by Git.

The fixture URL parameters are load=ready, load=pending, load=error, save=success, save=error, and delay=slow. The automated suites cover pending and failed loads, successful and failed saves, native control semantics, and document-order keyboard focus. DOM tests do not establish Safari styling, Safari keyboard behavior, screen-reader behavior, or platform minimums.

To build a Safari host manifest for a particular fixture, run the manifest writer after the build. For example:

~~~sh
node scripts/write-host-manifest.mjs react --load=pending --save=error --delay=slow
~~~

Repeat with preact, svelte, and reference to keep the state matched. This changes only the generated manifest under dist.

## Safari host route

Apple documents temporary loading of a web-extension folder through Safari Settings, Developer, Add Temporary Extension. It avoids an Xcode project, but Safari may require an unsigned-extension prompt or an existing developer setting. Use the route only if it works without changing Safari or macOS settings and without production signing or provisioning. If the required host path is unavailable under those constraints, stop the Safari lane and record the missing evidence.

This session verified that Safari 27.2 is installed. It could not bind to a Safari window, so no extension was loaded and no popup appearance, interaction, focus, or accessibility result is claimed. See evidence/host-observation.md.

## Results and selection

The implementation and dependency lock are task-owned. The required review, local results, and current evidence limits are recorded in docs/decision.md and evidence/. The build target and static dependency inventory are separate from runtime evidence for iOS 17, iPadOS 17, macOS 14, and Safari 27.2.
