---
description: "Use when adding or changing signposts, work counters, the seeded library, or a store's default location, or when measuring performance with Instruments."
applyTo: "{openclient-llm/Shared/Core/Performance/**/*.swift,openclient-llm-test/Core/Performance/**/*.swift}"
---

# Performance Measurement

Time is measured by a person with Instruments on a real device. Tests count work instead, because timing in CI is noise.

## Signposts

`PerformanceSignpost` is the only place that talks to `OSSignposter`. Its intervals use the bundle identifier as subsystem
and `Performance` as category, and stay on in Release. Names are fixed strings: never add user data to one.

| Name | From | To |
|---|---|---|
| `Launch` | The app's `init` | The first chat and its composer appear |
| `Chat Open` | Another chat tapped in the drawer | Its transcript appears |
| `First Token` | Send in a model chat | The first text or reasoning is in the chat's state |
| `Stream Flush` | A batch of streamed text | The chat's state holds it and the live reply announces it |
| `History Reload` | A reload of the history or of the chats that changed starts | The list, folders, and agent chats state are updated |
| `Conversation Save` | `ConversationRepository.save` starts | The chat and the widget snapshot are written |
| `iCloud Sync` | A library sync starts | It ends |

- `Launch` and `Chat Open` end in `onAppear`, just before the frame is on screen. `Stream Flush` covers the state change,
  not the drawing that follows; use the SwiftUI and Hitches instruments for that.
- An interval that ends with the message `abandoned` never reached its end. Leave it out of a measurement.
- Agent chats have no `First Token` or `Stream Flush` interval.
- Keep a call site to a line or two: `start` with `defer { span.end() }` inside one function, `begin` and `end` across types.

## Work Counters

- `WorkCounter` counts Keychain reads, decoded chats, built tool registries, decoded generated images, and texts rendered
  as Markdown on the caller's thread, and tells how much of it ran on the main thread. It records only in Debug builds and
  only for the task a test runs with a recorder, and the tasks that one starts.
- Count at the lowest level, below any cache, so a cache lowers the count.
- A count test of behavior that is still wrong uses a non-strict `XCTExpectFailure` that names the issue. The change that
  fixes the issue removes the marker.

## Seeded Library

A made-up library of 300 chats, among them one with 500 messages, one with 50 tool rounds, and one with six 12-megapixel
photos, plus 200 MCP tools. The same content is written on every device.

- It exists in Debug builds and in builds that set the `SEEDED_LIBRARY` compilation condition. A normal Release build does
  not contain it. Never set the condition in a workflow or in the project file.
- It is on only for a launch with the `-seededLibrary` argument. Nothing stores that choice.
- It runs in a profile of its own: its own folder in Application Support, user defaults suite, and Keychain service. iCloud,
  widgets, Spotlight, tips, and the Share Extension's inbox are off, and scheduled tasks are kept in the profile.
- If the library cannot be written, the app stops. It never falls back to the user's library.
- A store takes its default documents directory, user defaults, and Keychain service from `AppDataLocation`, never from
  `FileManager`, `URL.documentsDirectory`, or `UserDefaults.standard`. `SeededLibraryTests` checks the shared sources.
- Raise `SeededLibraryContent.version` when the content changes.

## Taking A Trace

### 1. Build

A baseline needs an optimized build. From the repository root, with the scheme `openclient-llm` for an iPhone or
`openclient-llm-macOS` for a Mac:

```sh
echo 'SWIFT_ACTIVE_COMPILATION_CONDITIONS = $(inherited) SEEDED_LIBRARY' > .derivedData/Seeded.xcconfig
xcodebuild build -project openclient-llm.xcodeproj -scheme openclient-llm -configuration Release \
  -destination 'platform=iOS,name=<your iPhone>' -xcconfig .derivedData/Seeded.xcconfig \
  -derivedDataPath .derivedData -allowProvisioningUpdates -skipPackagePluginValidation
```

Create `.derivedData` first if it is missing. Sign it with the team that owns the app
identifier (`DEVELOPMENT_TEAM=<team>`), not a personal team. Install the iPhone build with
`xcrun devicectl device install app --device '<your iPhone>' <path to the .app>`. The build has the app's own bundle
identifier, so it replaces the installed app. **Started without the argument, it opens your real library.** Never
distribute this build.

### 2. Prepare the seeded profile

1. In Instruments, choose the device and the app as target, and add `-seededLibrary` to its arguments.
2. Record once and wait for the history. This first launch writes the library, so do not measure it.
3. Add a chat server in Settings and pick a model. The seeded profile keeps both. For the tool measurement, turn on all
   seeded MCP tools in a chat. They are only definitions: a call to one fails.
4. Stop. Add `-resetSeededLibrary` for one launch whenever a run changed the chats; settings stay.

### 3. Record

1. Choose the SwiftUI template, then add the os_signpost, Time Profiler, Hitches, and Hangs instruments that it lacks.
2. Close other apps, turn off Low Power Mode, and let the device cool down.
3. Record one measurement at a time, five runs each, and write down the median and the worst.
4. In the os_signpost track, open the app's subsystem and the `Performance` category for the durations.

| Measurement | Steps | Read |
|---|---|---|
| Launch | Quit the app, record its launch | `Launch` |
| Chat open | From another chat, open "Seeded: 500 messages", "Seeded: 50 tool rounds", then "Seeded: 6 photos" | `Chat Open` for each |
| Streaming | In "Seeded: 500 messages", ask for a 2,000-word reply and leave the chat at the bottom | Hitch time per second (hangs on a Mac), `Stream Flush`, `First Token` |
| Search | Type "seeded chat 12" in the history search | Hitch time per second, longest main thread block |
| Save | Send a short message and wait for the reply to end | `Conversation Save`, `History Reload` |

`iCloud Sync` is always off in the seeded profile, so it can only be measured in a normal run with a library of your own.
Report the device, OS version, commit, and server model with the numbers, and post no trace taken from a real library.
