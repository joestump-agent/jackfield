---
description: "Use when changing Jackfield SwiftUI visuals, interaction feedback, accessibility, localization, or visible UI states."
---

# Jackfield UI Design

## Contract

- These rules define Jackfield's stable visual and interaction constraints. UI changes must follow them or update this
  specification deliberately in the same change.
- Use the surrounding feature code for concrete details not specified here, such as exact icons, copy, spacing, navigation,
  and animation values. Those details do not override this contract.
- Do not use this specification as a reason to redesign unrelated UI.
- Accessibility, motion, preview, and state-presentation rules apply to new or materially changed surfaces; they do not
  require unrelated retrofits of untouched views.

## Native Visual Language

- Prefer native SwiftUI controls, containers, materials, interactions, and platform conventions over custom replicas.
- Use Liquid Glass where the current hierarchy calls for a distinct surface or interactive control.
- Do not add glass to navigation, toolbar, tab, sidebar, or other system chrome that already supplies it.
- Avoid nested or overlapping glass surfaces that create double glass. Group related glass elements only when their
  composition requires it.
- Apply interactive glass only to interactive elements; preserve legibility over changing backgrounds and appearances.
- Use semantic system colors and semantic asset colors. Do not hardcode RGB or hexadecimal colors in views.
- Follow the system appearance. Do not force light or dark mode.

## Typography And Symbols

- Use semantic system text styles for the interface by default.
- Keep Poppins as a selective display accent where Jackfield already establishes it; do not turn it into the default UI
  typeface.
- Ensure custom typography scales relative to a Dynamic Type text style and does not clip at accessibility sizes.
- Prefer SF Symbols for generic actions, status, and concepts. Preserve custom artwork for Jackfield and provider branding.
- Use `AppLogoImage` for static Jackfield branding across the apps, including the privacy cover and the launch
  screen. The selected Home Screen icon appears in-app only in the Settings icon row and picker on iOS and iPadOS.

## Interaction

- Keep new or changed motion restrained, interruptible, and tied to meaningful state changes. Respect Reduce Motion when
  adding repeating, spatial, or decorative animation, and avoid animation that destabilizes live content.
- Preserve native keyboard, pointer, focus, context-menu, and touch behavior for each platform.
- Keep interactive targets reachable and clearly labelled when their visible content does not communicate the action.
- Confirm destructive operations that can remove user data or cannot be undone. Use the platform-native destructive role
  and retain a clear cancellation path.

## Accessibility And Localization

- Localize every user-facing source string in English according to the repository localization rules.
- Write ellipses as three ASCII periods (`...`), never as `…` (U+2026), in app-authored UI strings, including
  localization keys and translations in `Localizable.xcstrings`. Keep Swift literals and catalog keys identical.
- Use localized SwiftUI literals, `String(localized:)`, or `LocalizedStringResource` according to the receiving API. Keep
  user, model, server, tag, and filename data verbatim. Permission prompts are maintained in localized
  `InfoPlist.strings`; do not edit `Localizable.xcstrings` manually.
- Support VoiceOver with meaningful labels, values, hints when needed, logical reading order, and no interaction available
  only through visual position, color, hover, or gesture.
- Preserve sufficient contrast, Dynamic Type reflow, text selection where expected, and platform-appropriate target sizes.
- Do not encode meaning solely through color or animation.

## Launch Presentation

- During launch loading, fade and scale in the Jackfield mark over a soft blue and cyan glow on iOS, iPadOS, and macOS,
  regardless of the selected app icon. Use an ice-white or midnight-blue background following system appearance. Fade in
  the Poppins SemiBold wordmark with a subtle rise. With Reduce Motion, show the final mark, glow, and wordmark
  immediately.
- Never wait for the animation to advance launch. Show a small progress indicator if loading continues beyond it.
  Fade into destinations other than welcome over 200 ms.
- On first run, keep the same logo, wordmark, and glow mounted as they rise into the welcome layout. Reveal the
  introduction, benefits, and actions progressively. With Reduce Motion, present the layout immediately. Returning
  from server configuration shows the final mark without replaying the animation.
- Welcome offers server setup and one secondary action to set up later. Keep the progress indicator off welcome;
  count only server configuration and confirmation as steps 1 and 2, including for VoiceOver.
- On macOS, present both setup steps in a centered, content-sized card over the adaptive launch background and glow.
  Keep navigation and footer actions visible while the body scrolls when space is limited.

## Launch Announcements

- The app never fetches remote configuration. Do not add remotely controlled maintenance screens, forced updates,
  banners, or release notes.
- Omit automatic App Store review requests in `MACOS_DMG` builds.

## Settings

- Settings is a hub. The root is a grouped list of destination rows on iOS, iPadOS and macOS, and each row pushes a page
  that holds that topic's sections. No segmented controls and no nested tab bars.
- The root, in order: App Icon (iOS and iPadOS only, a section and not a destination); Server and iCloud Sync; Models,
  Agents, Personalization, Tools and Skills; General and Support & About.
- The pages: Server (the server section), iCloud Sync, Models (three rows: Chat, Images, Speech), Agents (the kagent
  server and sign-in), Personalization (Personal Context, Memory, Customization and Memory Cloud), Tools (three rows:
  Built-In, Web Search, MCP Servers), Skills, General (Show Token Usage, Show Agent Debug Details, Hide Content in App
  Switcher and Notifications) and Support & About (Help, About, App Data). Tools > Built-In opens the built-in tools
  sheet; Tools > Web Search and Tools > MCP Servers push their own page. Models > Chat, Models > Images and Models >
  Speech push their own page, and Personalization > Customization pushes the customization picker.
- A root row shows a one-line current value only from state that is already loaded, and never starts a request to get
  it: the Server row shows the server host or Not Configured, the iCloud Sync row shows On or Off, and the Agents row
  shows the signed-in user or Not Signed In.
- The Models page shows the same for its rows once the model catalog has loaded: Chat shows the selected chat model's
  name, and Images shows the selected generation and vision models or None. The Personalization page loads the catalog
  too, so its Customization row shows the selected customization model or None. While the catalog loads, the rows show
  without a value.
- There is no Settings tab and no Models row in a Mac sidebar. The app has one root, the chat, and the drawer's
  Settings gear opens Settings: as a sheet on iPhone and iPad, and as the Settings window on macOS (an ordinary window
  scene, not the system Settings scene), also reached with Command-comma.
- Lists you browse or manage are pushed pages; editors with Save and Cancel are sheets.
- Alerts, sheets and the lifecycle observers hang off the Settings navigation stack, so a state-driven alert presents
  from any page and the observers run once per visit to Settings. On macOS the Settings window holds that same stack, so
  pages push and the back button sits in a standard toolbar.

## Settings Support

- Show Help. Do not add tips, subscriptions, or third-party feedback SDKs. Add a rating row only once Jackfield has its own
  App Store listing.
- In About, link the source code, license, and original project, and keep the footer crediting OpenClient and Arturo
  Carretero Calvo with the license and no-warranty notice. The AGPL requires these notices.
- In About, also link Privacy Policy and Terms of Use. They open the hosted pages under `Constants.URLs.website` and stay
  hidden if it is `nil`.

## Model Parameter Editor

- Settings > Models > Chat and each chat's Model Parameters action share the same modal editor and controls. The global
  editor saves installation defaults; the chat editor saves only conversation overrides. Save the four options
  together on Done; Reset clears the draft and takes effect on Done. Dismissing without Done discards edits. Explain whole-block
  precedence in the editor, and show conversation cost only when opened from a chat with available pricing and usage.

## Models Catalog

- Use the same provider logo in model rows, audio rows, and model details. Match the provider, not the model ID.
  Tint monochrome templates (OpenAI, Groq, xAI, LM Studio) with the primary color in both appearances;
  preserve full-color artwork.
- Settings > Models > Chat lists the Local and Cloud chat models and the Model Parameters row, Models > Images holds
  the Image and Vision section, and Models > Speech holds Text to Speech, Realtime and Speech to Text followed by the
  speech server section. The three pages share one catalog and one request; opening a page never fetches it again.
- Each page shows the catalog's loading, no server, no models and error state as its first section, with Retry on an
  error. Refresh stays on every page: a toolbar button, and pull to refresh on iOS.
- While the initial server catalog loads, center one spinner in the page so it has no row background, separator or
  visible label. Keep available models interactive. For subsequent refreshes, center progress over
  the refresh icon without resizing the button or inserting rows. During pull-to-refresh, use only the native
  list indicator. Models > Speech keeps the speech server section on screen beneath the spinner, because the speech
  server does not depend on the chat server's catalog.
- Present model details from the Settings > Models pages so catalog updates keep the sheet open.

## Model Capability Editor

- Model Info includes an Automatic Capabilities toggle, enabled when no manual override exists. Automatic mode displays
  detected capabilities; manual mode starts from the effective selection and offers the existing capability flags except
  Text, which remains the fallback label rather than an editable switch.
- Edit a local draft in the detail sheet. Done saves the complete selection or removes the override in automatic mode;
  Cancel or dismiss discards edits. Explain server-specific precedence and that open chats keep their loaded capabilities.
- Update the Settings > Models lists and their image/vision selectors after saving without refetching the catalog or notifying chats.
  Keep the server identity captured when the detail was opened so edits cannot be saved against a different server.
- On iOS, keep each Image and Vision selector on one line. Give the role label priority and truncate long model IDs
  in the closed selector; retain the full IDs in the menu.
- The Automatic Capabilities toggle hosts a shared TipKit tip explaining manual selection. Show it only in automatic mode,
  invalidate it when the user switches to manual, and include it in the existing feature-tip eligibility reset.
- Sort capability labels in the Settings > Models lists and detail (including manual toggles) using localized comparison of their
  translated labels.

## Advanced Server Settings

- Settings > Server opens Advanced Server Settings as a native shared sheet, with Send Chat ID above Custom Headers.
- Send Chat ID is disabled by default and reveals a header-name field when enabled. Explain that the option is needed only
  for servers requiring a conversation identifier, that Jackfield supplies a stable ID for each chat, and that model listing
  and connection tests omit it. Never ask the user to enter the ID value. Validate the name and collisions with static headers.
- Each row edits a name and an initially concealed, revealable value, and supports explicit deletion. Add Header creates
  a draft row. Show validation errors beside the affected fields and disable Done while the draft is invalid.
- Cancel or dismiss discards modal edits. Done copies valid edits into the Server draft; the existing Server Save action
  persists URL, API key, static headers, and the optional chat-ID header name together, preserving capitalization and row order
  even when effective values are unchanged. Explain this two-step behavior in the sheet. Test Connection uses that draft,
  omitting the automatic chat-ID header.
- Applying changed headers clears the saved/connection status. A failed save retains the draft and the existing persistence
  error/retry presentation. Editing server configuration cancels checks and rejects their stale completions.

## Skills

- The Settings > Skills page stays compact: a status row, a refresh action, and one destination row that opens the
  management sheet, instead of listing every discovered skill inline.
- The sheet is a native shared NavigationStack with the skill list, an upload action, and Refresh/Done toolbar items.
  Each row shows the skill name and description with an enable toggle and a delete action.
- Deleting a skill removes it from the server for every user. Confirm it with a destructive alert that names the skill.
- Reuse the section's loading, empty, and failed presentations inside the sheet, and keep the upload progress state
  visible on the upload row while a .zip archive is being sent.

## Visible States

- New or materially changed primary surfaces must distinguish loading, unavailable, empty, and failed states rather than
  presenting unexplained blank content. Structural subviews may intentionally render no content.
- Reuse the feature's existing loading, empty, error, disconnected, disabled, and in-progress presentations.
- Keep recoverable errors near their context with an available recovery action when one exists; reserve blocking
  presentation for decisions that require it.
- Do not expose raw implementation errors or credentials in user-facing UI.
