---
description: "Use when updating CHANGELOG.md, choosing a version or build number, writing TestFlight and App Store release notes, or synchronizing app versions."
applyTo: "{CHANGELOG.md,README.md,TestFlight/*.txt,openclient-llm.xcodeproj/project.pbxproj}"
---

# Release Version Workflow

Read this specification together with `changelog.instructions.md` whenever a request adds or changes a changelog entry.
A numbered changelog release is an atomic version update: keep active app-version references in sync without changing
historical release data.

## Required Questions

Before a numbered release edit, inspect the latest numeric changelog header and explicitly ask for any missing value:

1. Marketing version (`MAJOR.MINOR.PATCH`).
2. Build number.

Include the current values as context. Do not infer or increment either value, and do not edit until both are known.

If the user explicitly wants an `Unreleased` entry, confirm that choice instead of requiring a numeric version and build.
An `Unreleased` entry does not change TestFlight notes or any active app-version reference.

## Changelog Release

- Format a numbered header as `## [MAJOR.MINOR.PATCH-build-N] - YYYY-MM-DD`.
- Use the exact version and build chosen by the user; normalize a bare build number such as `78` to `build-78`.
- Use the current date unless the user supplies a different release date.
- Follow `changelog.instructions.md` for section order, entry wording, and what belongs in the changelog.
- Create a new section for every published build, even when its marketing version matches the previous build.
- Never replace, rename, merge into, or otherwise repurpose a historical build section.

## Active Version Synchronization

For every numbered release, locate and synchronize the chosen marketing version in:

1. The new release header in `CHANGELOG.md`, together with the chosen build number.
2. Every existing `TestFlight/*.txt` file, following the shared release notes rules below.
3. `MARKETING_VERSION` in every shipping app and extension target, for Debug and Release configurations.
4. Both the badge URL and alt text of the version badge in `README.md`.

Do not rely only on a blind repository-wide replacement. Search for the previous active version and classify each match so
historical releases and unrelated version numbers remain unchanged.

## Publishing

Pushing to `main` runs `release.yml`, `macos-dmg.yml` and `testflight.yml`. All three read the newest section of
`CHANGELOG.md` through `.github/scripts/release_info.py`.

- A dated header publishes `v<version>` with the section as release notes, and `v<version>-macos` with the notarized DMG.
- An `Unreleased` header publishes nothing, so `develop` can be merged into `main` without making a release.
- A version that is already published is left alone. Publish another build under a new section.
- The DMG needs the repository variable `APPLE_TEAM_ID` and these secrets: `CSC_LINK` and `CSC_KEY_PASSWORD` (the
  Developer ID Application certificate as a Base64 `.p12`, and its password), `APPLE_API_KEY_BASE64`,
  `APPLE_API_KEY_ID` and `APPLE_API_ISSUER` (an App Store Connect API key for notarization), and
  `MACOS_PROVISIONING_PROFILE_BASE64` and `MACOS_WIDGETS_PROVISIONING_PROFILE_BASE64` (Developer ID profiles for the
  app and its widgets). If any is missing, the workflow stops before building and names it.
- A dated header also uploads the iOS and Mac apps to TestFlight as that version and build. A platform that already has
  the build is skipped. The Mac app on TestFlight keeps the App Sandbox; only the DMG runs without it.
- To upload a build between releases, run the TestFlight workflow by hand on any branch. It is numbered
  `<last released build>.<run number>`, such as `155.7`, which sorts before the next release.
- TestFlight uses the same variable and secrets as the DMG. Apple holds the App Store certificate and signs through the
  API key, which needs the Admin role.
- The uploads run on the self-hosted Mac, like the CI jobs, so it has to be on and online.
- The workflow does not send `TestFlight/*.txt` to App Store Connect. Paste them in by hand, within Apple's
  4,000-character limit.

## Values That Must Remain Stable

- Keep every shipping target's checked-in `CURRENT_PROJECT_VERSION` stable at `1`. Deployment supplies the published
  build number; the user-supplied build belongs in the changelog header.
- Keep the unit-test target's `MARKETING_VERSION` at `1.0.0`.
- Do not synchronize release versions into tests or mocks.
- Do not change historical changelog headers or entries.
- Do not change unrelated project, schema, backup-format, deployment-target, package, or fixture versions.

## Shared TestFlight and App Store Release Notes

The same `TestFlight/*.txt` files are used in TestFlight and later published as the App Store’s “What’s New” text.
Despite the `WhatToTest` filenames, write final copy for app users from the start. Omit testing instructions, beta
references, and internal implementation details.

Update every existing locale for each numbered build without a separate prompt or new locale files. Preserve each
file’s greeting, blank lines, `•` bullet style, punctuation, final bug-fixes and improvements bullet, and
thank-you paragraph with the OpenClient credit. Replace only the version-specific bullets before that final bullet. Do not add
version or build headings or release history.

Summarize the current version’s user-visible changes from `CHANGELOG.md`, leading with the most useful improvements.
When preparing another build of the same version, retain changes still relevant since the last App Store release.
Keep the same changes in the same order across locales, using natural phrasing in each language. Always end the list
with the existing localized bug-fixes and improvements bullet, even when it is the only bullet.
