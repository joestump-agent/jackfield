---
description: "Use when deciding how Jackfield SwiftUI code and behavior are shared or adapted across iOS, iPadOS, and macOS."
---

# Jackfield SwiftUI Multiplatform Structure

## Contract

- The Xcode project defines actual target membership; this specification defines how shared and platform-specific UI must
  be structured. Keep both aligned in every architectural change.
- Do not introduce a new navigation hierarchy, shared abstraction, or platform behavior unless the requested change also
  updates the applicable specification and structural documentation.
- Verify behavior on every target affected by a shared view; visual parity is not a substitute for native behavior.

## Shared And Platform-Specific Code

- Shared app UI and feature code lives under `openclient-llm/Shared/` and is compiled by the iOS and macOS app targets.
- Keep platform app entry points, lifecycle, commands, menu bar, and independent platform-only UI in the platform target
  directory. A focused platform extension tightly coupled to a shared feature may remain beside that feature behind a
  file-level platform guard.
- Keep a view shared when its structure and behavior are substantially the same. Use a small `#if os(...)` branch for a
  localized platform difference.
- Split platform implementations when composition or interaction is fundamentally different. Do not accumulate broad
  conditional branches inside a nominally shared view.
- Feature-owned components stay with their feature. Move a component to shared core only when it has real cross-feature
  use.

## Deliberate Adaptation

- Prefer native SwiftUI APIs available to all affected deployment targets.
- Choose controls, presentation, density, focus, keyboard handling, pointer behavior, menus, commands, sheets, popovers,
  toolbars, and window behavior deliberately for each platform.
- Let iPadOS adapt to size class, input method, and available width; do not treat it as either a stretched iPhone or a Mac.
- Preserve system-provided chrome and behavior. Do not recreate it in shared content or layer custom Liquid Glass over it.
- Guard platform-only APIs at the narrowest useful scope and keep unsupported code out of the other target's compilation.
- Share user-visible capability where appropriate, but allow platform-native routes to that capability to differ.

## Navigation

- The app has one root on iOS, iPadOS and macOS: the chat. There is no tab bar and no Mac sidebar of destinations.
  `HomeView` owns the root, the `ConversationListViewModel` the drawer lists, the `A2AOpenChatsViewModel` that
  holds the open agent chats, and the `ModelChatOwner` that holds the model chat on the root.
- `HomeView` renders again whenever anything it reads changes, so it never makes a `ChatViewModel` while it renders: the
  owners make each chat once. It reads only what decides the root. Of the history that is `isLoaded`, never `state` or
  the chats, and `CompactDrawerLayout` is what reads whether the compact drawer is open.
- Everything but the chat lives in the drawer, `ChatDrawerView`, which is shared. At compact width it slides over the
  chat's leading edge; at regular width and on macOS it is the `NavigationSplitView` sidebar, beside the chat. The
  compact drawer and the edge swipe that opens it are iOS-only, under `#if os(iOS)` in the shared
  `CompactDrawerLayout`; do not move them into a platform target or duplicate the drawer per platform.
- The chat's leading toolbar button toggles the drawer, except on macOS, where `HomeView` passes no action and the
  window's own sidebar toggle serves. Keep that decision in `HomeView`, not in `ChatView`.
- Settings is a sheet presented by `HomeView` on iOS and iPadOS, and on macOS a `Window` scene with the id
  `SettingsWindow.id`, which the gear and the app menu's Settings… command (⌘,) open through `openWindow`. It is not the
  system `Settings` scene: that scene draws a pushed page's toolbar items as preference tabs and gives a
  `NavigationStack` of `List`s no size. `SettingsView` is shared; only the presentation differs.

## View Responsibilities

- Views render current observable state and send user events through the feature's established interfaces.
- Keep platform presentation decisions in views or focused platform adapters; keep shared domain behavior independent of
  platform UI.
- Represent loading, empty, error, disabled, and in-progress states explicitly, following the general UI specification.
- Preserve state across adaptive layout changes unless the current feature intentionally resets it.

## Previews

- Provide preview coverage for new or materially changed primary screens and reusable visual components, in the same file
  or an existing dedicated preview file. Existing views and widgets may rely on their current composed or timeline
  snapshots until they are changed.
- Cover the meaningful states and layout variants needed to understand a component, not an exhaustive snapshot matrix.
- Include representative compact and wide contexts when adaptation is part of the component's responsibility.
- Platform adapters and infrastructure-only views may rely on a composed parent preview when that exercises their UI.
- Keep previews deterministic, lightweight, localized through source strings, and independent of live services or secrets.
