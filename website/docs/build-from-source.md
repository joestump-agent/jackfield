---
title: Build from source
description: Build and run Jackfield with Xcode.
---

There is no App Store, TestFlight or `.dmg` download yet, so this is how you install Jackfield today.

## What you need

- A Mac with Xcode 26 or later.
- A device or simulator with iOS or iPadOS 26.5 or later, or a Mac with macOS 26.6 or later.

## Build and run

1. Clone the repository:

   ```bash
   git clone https://github.com/joestump-agent/openclient-llm.git
   cd openclient-llm
   ```

2. Open the project in Xcode:

   ```bash
   open openclient-llm.xcodeproj
   ```

3. Pick a scheme: `openclient-llm` for iPhone and iPad, or `openclient-llm-macOS` for Mac.
4. Pick a device, simulator or your Mac, then run.

The project and its schemes still use the name of the original project, OpenClient.

## Run on your own device

Simulator builds need no Apple developer account. To run on a device, or to test iCloud, widgets or sharing in a signed build:

1. Open **Signing & Capabilities** and choose your own team for each target.
2. Change the bundle ID, app group and iCloud container to your own. The ones in the project belong to the maintainer's account.

Keep those changes out of any pull request.

Downloaded on-device models need a physical device with Apple silicon. They do not run in the iOS Simulator.

## Contribute

The [contributing guide](https://github.com/joestump-agent/openclient-llm/blob/develop/CONTRIBUTING.md) covers branches, code style and tests. Pull requests go to `develop`.
