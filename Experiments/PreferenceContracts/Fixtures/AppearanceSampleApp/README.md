# Appearance sample host

This macOS app opens the Issue #15 appearance editor with a local preference store, the shared resolver bundle, and the maintained renderer. It provides a small host for exercising the native controls without adding extension permissions or production wiring.

From the repository root, build both generated bundles and launch the host:

```sh
npm ci --prefix Experiments/PreferenceContracts/Web
npm run build --prefix Experiments/PreferenceContracts/Web
npm ci --prefix WebsiteRenderer
npm run build --prefix WebsiteRenderer
swift run --package-path Experiments/PreferenceContracts AppearanceSample
```

The host accepts these optional environment variables:

- `PREFERENCE_STORE_PATH` selects the SQLite file. By default, it uses `~/Library/Application Support/PreferenceContractsAppearanceSample/preferences.sqlite`.
- `PREFERENCE_RESOLVER_PATH` selects `resolver.js`. By default, the host uses `Experiments/PreferenceContracts/Web/dist/resolver.js`.
- `PREFERENCE_RENDERER_PATH` selects the generated `WebsiteRenderer/.build` directory. By default, the host uses that directory from the repository root.
- `PREFERENCE_SAMPLE_URL` sets the site identity used by host and page scopes. It defaults to `https://example.com/appearance-sample`; the sample page itself is local.
