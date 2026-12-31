# Contributing to Jackfield

Bug reports, ideas and code are all welcome. This page covers what to do for each one.

## Report a bug

Use the **Bug report** form in [GitHub Issues](../../issues). A useful report has:

- The app version and build, and the device and system version
- The steps that cause the problem, what you expected and what happened
- The server and model you used, with logs or screenshots if they help

Remove API keys, private addresses and personal data first. Issues are public.

## Suggest a feature

Use the **Feature request** form. Start with what you are trying to do, because that helps more than a design. If neither form
fits, open a blank issue.

Please write issues and pull requests in English. The forms add a label for you. Add others if you have permission.

## Change the code

### Set up

You need a Mac with macOS 26 and Xcode 26 or later. A LiteLLM server helps when you test server features, and
[LiteLLM.md](LiteLLM.md) shows how to run one.

Fork the repository, clone your fork, and open the project:

```bash
open openclient-llm.xcodeproj
```

You can also build in a terminal:

```bash
xcodebuild build -project openclient-llm.xcodeproj -scheme openclient-llm \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max'
```

Simulator builds need no Apple developer account. To run on a device, or to test iCloud, widgets or sharing in a signed build,
choose your own team in **Signing & Capabilities** for each target. The bundle ID, app group and iCloud container
(`wtf.stump.jackfield`, `group.wtf.stump.jackfield.shared` and `iCloud.wtf.stump.jackfield`) belong to the maintainer's account. Use your
own while you work, and leave them out of your pull request.

The Mac app keeps server settings and other credentials in the data protection keychain, which only accepts a build signed
with a team and a provisioning profile. An ad-hoc or "Sign to Run Locally" build runs, but setup fails with "The server
configuration could not be saved." Choose your team for the macOS target to save settings.

The Share Extension and iOS widget extension use `wtf.stump.jackfield.share-extension` and
`wtf.stump.jackfield.ios-widgets`. The earlier IDs (`wtf.stump.jackfield.ShareExtension` and
`wtf.stump.jackfield.widgets`) are registered to another Apple team and cannot be provisioned.

If you use a coding agent, [AGENTS.md](AGENTS.md) has its instructions, and `.agents/skills/` has skills for building and testing
with XcodeBuildMCP.

### Make the change

1. Branch from `develop`. Name the branch `feature/...` for a feature or `bugfix/...` for a fix.
2. Read the files in [specs/](specs) that cover the part you are changing. If your change alters what they describe, update them too.
3. Add or update tests, and run the ones that cover your change. There are no tests against a real server yet.
4. Build without warnings. SwiftLint runs as part of the build.
5. Push to your fork and open a pull request to `develop`.

The project uses Git Flow, so the maintainer handles release and hotfix branches.

### Match the code around you

| Topic | What we do |
|---|---|
| Language | Swift 6 with strict concurrency, and `async`/`await` in preference to Combine |
| Interface | SwiftUI, with `@Observable` and not `ObservableObject` |
| Isolation | The two app targets default to `MainActor`. Tests and extensions do not. |
| Naming | The [Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/) |
| Files | One public type in each file, with the same name, and `// MARK: -` between sections |
| Previews | Main screens and shared components have one, in the same file or in `Type+Previews.swift` |
| Limits | [.swiftlint.yml](.swiftlint.yml) sets them. Force unwraps and force casts are errors. |

### Write it up

Start each commit message with a verb that says what the commit does, such as `Fix model list not refreshing on reconnect`.

In the pull request, cover one feature or fix, fill in the template, and say what changed and why. Link the issue it closes, for
example `Closes #12`. Never commit a key or password.

## Text and images

[specs/brand-voice.instructions.md](specs/brand-voice.instructions.md) describes how Jackfield sounds. Do not bring in text or
pictures from OpenClient's website, README or store pages. Take screenshots from Jackfield itself, running in the Simulator.

## The agreements

Please follow the [Code of Conduct](CODE_OF_CONDUCT.md). Contributions are published under the project's license, and by sending one
you agree to the [Contributor License Agreement](CONTRIBUTOR_LICENSE_AGREEMENT.md).
