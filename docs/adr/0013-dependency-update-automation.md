---
status: accepted
date: 2026-12-17
---

# Dependabot for npm and GitHub Actions

## Decision

Use GitHub Dependabot version updates for the two npm package directories and GitHub Actions. Check weekly. Group compatible npm minor and patch updates within each directory; leave major updates in separate pull requests. Require ordinary review and the existing applicable CI checks. Do not enable auto-merge.

Dependabot reads this configuration from the default branch. The file starts scheduled updates only after it reaches that branch.

## Coverage

The npm entries cover `WebsiteRenderer` and `Experiments/PreferenceContracts/Web`. Their existing workflows run on pull requests and install from the checked-in lockfiles before running their package checks: [website-renderer.yml](../../.github/workflows/website-renderer.yml) and [preference-contracts.yml](../../.github/workflows/preference-contracts.yml).

The GitHub Actions entry covers the workflows in `.github/workflows`. Each external action remains pinned to its existing full commit SHA. Same-line comments identify the verified release tags so Dependabot can recognize the version without replacing the SHA:

| Action | Pinned commit | Verified release tag |
| --- | --- | --- |
| `actions/checkout` | `11d5960a326750d5838078e36cf38b85af677262` | `v4.4.0` |
| `actions/setup-node` | `49933ea5288caeca8642d1e84afbd3f7d6820020` | `v4.4.0` |
| `actions/upload-artifact` | `cf430e030ddbb5b0abf93d22962f4752f3646cd9` | `v7.0.2` |

These tags were checked against their upstream repositories before adding the comments. GitHub documents the same-line tag comment format for SHA-pinned actions in its [secure-use guidance](https://docs.github.com/en/actions/reference/security/secure-use).

## Kept manual

There is no SwiftPM entry. The production package and Xcode workspace `Package.resolved` files are a coordinated pair; [application.yml](../../.github/workflows/application.yml) compares their resolved pins. Keep both manual until a representative Dependabot pull request updates both and passes that parity check. The separate experimental Swift package lock also remains manual.

Dark Reader’s pinned revision and custom version or archive-checksum declarations, including the Swift tooling checksum, remain manual. This stage does not change versions, pins, lockfiles, alert settings, repository permissions, secrets, or workflow behavior.

The Preference Contracts Web package’s `tldts` dependency and `tldts-previous` npm alias also remain manual. Domain-scope keys carry the parser labels `tldts-7.6.4` and `tldts-6.1.86`; an isolated dependency update could leave either label out of step with the parser it identifies. Re-enable these packages only through a coordinated update that changes both parser pins, their labels, and the migration and conformance evidence together.

## Review and qualification

Dependabot pull requests use the normal review process and applicable existing workflows. For Dependabot-triggered `pull_request` workflows, GitHub documents a read-only `GITHUB_TOKEN`; ordinary Actions secrets are unavailable. The current workflows do not reference Actions secrets. The `storekit-access-integration.yml` workflow is manual-only, so its action steps are not exercised by an ordinary pull request run; no automatic qualification is claimed for that workflow.

Recent successful [Application](https://github.com/danielbyon/safari-dark-mode-extension/actions/runs/49988545010/job/154086342664) and [Preference contracts](https://github.com/danielbyon/safari-dark-mode-extension/actions/runs/49988544895/job/154086419333) jobs identify a GitHub-hosted `xcode-27-arm64` image. Their setup logs do not establish a restricted egress policy. This decision makes no network-isolation claim. Keep updates as pull requests and require review and applicable checks before merge.

Dependabot starts scanning these entries only after the reviewed configuration reaches the default branch. The first bot pull request for each npm directory should confirm that its manifest and lockfile update together and pass that directory’s checks. The first Actions update pull request should confirm that Dependabot preserves full-SHA pins and that tag comments identify the expected releases. Swift remains manual until its two-lockfile path is separately demonstrated.

GitHub references: [Dependabot version-update configuration](https://docs.github.com/en/code-security/how-tos/secure-your-supply-chain/secure-your-dependencies/configure-version-updates), [Dependabot workflow permissions](https://docs.github.com/en/code-security/reference/supply-chain-security/dependabot-on-actions), and [SHA-pinned action comments](https://docs.github.com/en/actions/reference/security/secure-use).
