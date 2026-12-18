---
name: local-deploy
description: Use when building a signed Debug build of the app to run on a real iPhone, iPad, or this Mac for manual testing, and when asked to deploy, install, push, or sideload the app to a device, to /Applications, or over WiFi. Also use when an on-device build fails with a signing or provisioning error, when the app cannot save a server configuration, or when saved settings are missing after installing a local build.
---

# Local Deploy

Builds a Debug app that runs on a real iOS device and on the Mac. Simulator builds and tests belong to the
`xcode-verify` skill; this skill only covers signing and installation.

Everything here runs on the operator Mac, from a repository checkout.

## Rules

- Sign with the Jackfield team, `2DH5LH8YX8`. Saved server configurations live in the keychain under that team, so a
  build signed with any other team cannot read them.
- Keep the repository bundle identifiers. A renamed identifier starts the app with empty data.
- Apply signing settings only in a throwaway checkout. Never commit them, and never use `git stash` to set them
  aside: the stash list is shared by every worktree.
- Replace `/Applications/Jackfield.app` only when the request is to install to the laptop. Quit the running app
  first.

## Why the project file needs changes

- The project sets no development team, so `xcodebuild` stops with "requires a development team".
- The team's automatic provisioning profiles carry no iCloud container and no app group, so the project's full
  entitlements fail with "doesn't match the entitlements file's values". A local build therefore uses reduced
  entitlements.
- The macOS app must keep `keychain-access-groups`. Without it the data protection keychain is unavailable and the
  app shows "The server configuration could not be saved".
- The iOS Share and Widgets extensions get no entitlements, so the shared app group is unavailable to them.

The consequence is the same on both platforms: iCloud sync and the shared app group do not work in a local build.
Say so when reporting an install.

## Procedure

1. Create a throwaway checkout of the revision to test. Do not build from a checkout that holds other work.

    ```sh
    # operator Mac, from the repository
    git fetch origin
    git worktree add --detach .claude/worktrees/deploy <branch-or-ref>
    ```

2. Apply the signing settings. The script writes the reduced entitlements files and points the project at them,
   then prints the resulting settings.

    ```sh
    sh .agents/skills/local-deploy/scripts/local-signing.sh .claude/worktrees/deploy
    ```

   Set `JACKFIELD_TEAM` only when signing with a different team.

3. Build. Each build takes several minutes.

    ```sh
    cd .claude/worktrees/deploy
    xcodebuild -project openclient-llm.xcodeproj -scheme openclient-llm -configuration Debug \
      -destination 'generic/platform=iOS' -derivedDataPath /tmp/jackfield-dd-ios \
      -allowProvisioningUpdates build
    xcodebuild -project openclient-llm.xcodeproj -scheme openclient-llm-macOS -configuration Debug \
      -destination 'platform=macOS' -derivedDataPath /tmp/jackfield-dd-macos \
      -allowProvisioningUpdates build
    ```

4. Check the result before installing. Both commands must print the team identifier.

    ```sh
    codesign -dv /tmp/jackfield-dd-ios/Build/Products/Debug-iphoneos/openclient-llm.app 2>&1 | grep TeamIdentifier
    codesign -dv /tmp/jackfield-dd-macos/Build/Products/Debug/Jackfield.app 2>&1 | grep TeamIdentifier
    codesign -d --entitlements :- /tmp/jackfield-dd-macos/Build/Products/Debug/Jackfield.app | grep -A1 keychain
    ```

5. Install on the iPhone over WiFi. `available (paired)` in the device list is enough; a cable is not required.

    ```sh
    xcrun devicectl list devices
    xcrun devicectl device install app --device <udid> \
      /tmp/jackfield-dd-ios/Build/Products/Debug-iphoneos/openclient-llm.app
    xcrun devicectl device process launch --device <udid> --terminate-existing wtf.stump.jackfield
    ```

6. Install on this Mac.

    ```sh
    osascript -e 'quit app "Jackfield"'
    rm -rf /Applications/Jackfield.app
    ditto /tmp/jackfield-dd-macos/Build/Products/Debug/Jackfield.app /Applications/Jackfield.app
    open -a /Applications/Jackfield.app
    ```

7. Remove the throwaway checkout and build output. Both are large.

    ```sh
    git worktree remove --force .claude/worktrees/deploy
    rm -rf /tmp/jackfield-dd-ios /tmp/jackfield-dd-macos
    ```

## Confirming the build carries the change

Debug builds keep the app code in a separate debug library, so search that file rather than the small launcher
executable. The count must be greater than zero.

```sh
nm /tmp/jackfield-dd-ios/Build/Products/Debug-iphoneos/openclient-llm.app/openclient-llm.debug.dylib | grep -c <SymbolName>
```

## Troubleshooting

- **"requires a development team"**: the signing script did not run in the checkout being built.
- **"Provisioning profile ... doesn't match the entitlements file's values"**: the build is using the project's own
  entitlements. Re-run the script and build again.
- **Server configurations are missing or cannot be saved**: check the team identifier and the keychain entitlement
  with the commands in step 4.
- **The iPhone is not listed as available**: unlock it and confirm it is on the same WiFi network, then run
  `xcrun devicectl list devices` again.

## Completion Criteria

- Report the revision built, where each build was installed, and that it was launched.
- State that iCloud sync and the shared app group are unavailable in the build.
