---
description: "Use when handling credentials, sensitive data, user or remote input, networking, persistence, logging, cryptography, authentication, or extension boundaries."
---

# Security

Apply these rules to new or materially changed paths while keeping reviews and edits within the requested scope.

## Data Classification And Storage

- Classify data before persisting or sharing it. Credentials, tokens, private keys, and equivalent secrets belong in
  `KeychainManager`, never `UserDefaults`, logs, source code, or plain files.
- `KeychainManager` uses the data protection keychain on every platform. The macOS app declares a
  `keychain-access-groups` entitlement for its own app identifier so that keychain stays available to any team-signed
  build; ad-hoc builds get `errSecMissingEntitlement`. Keychain failures log only the operation and its status code.
- `KeychainManager` keeps the values it read in `KeychainCache`, one lock-protected cache in process memory that every
  instance shares, so a check that runs for each streamed token does not query the Keychain. The cache holds only what a
  successful read returned: a failed read and an absent item are never kept, and nothing in it reaches disk or logs.
  Every write and delete goes through `KeychainManager`, which drops the item before the change and keeps no read that
  overlaps it, so a value read back to confirm a write comes from the Keychain and a slow read cannot restore a replaced
  or deleted credential. Resetting the app's data drops every item of the service. OAuth and OpenID Connect sign-ins
  bypass the cache, because a refresh token can be single use. No item is synchronizable or shared with another target;
  caching one that is needs a way to notice outside changes first.
- When credentials move between Keychain entries — from legacy agent ids to a shared credential key, for example — the
  destination credential and its sign-in metadata are stored before a selected source entry is deleted. A failed write is
  retried on the next read rather than losing the credential. A failed read is told apart from a genuinely absent entry;
  a valid readable legacy credential remains usable as fallback, but is not promoted or cleaned up ambiguously. Source
  cleanup removes only entries proven to belong to the same credential identity and never discards a different valid
  credential or the only usable metadata.
- Store app-facing non-sensitive user preferences through `SettingsManager`. App Group snapshots, cross-process signals,
  migration markers, caches, and other specialized state may use dedicated stores. A2A host sign-in settings contain only
  an endpoint origin, OpenID Connect issuer/discovery metadata and which token to send; access, refresh and ID tokens
  remain in Keychain records bound to the agent endpoint origin.
- Send an agent the access token unless the user chose the ID token for that host. An ID token carries more about the
  person, so it is never sent by default, never kept for a sign-in that no agent on its credential key is sent, and never
  sent past the expiry it states.
- Choose Keychain accessibility from the actual access requirement. Prefer device-only accessibility when migration is not
  required, and enable synchronization only for an explicitly designed feature.
- Treat values compiled from build configuration into an app bundle as recoverable client configuration, not privileged
  server-side secrets. Keep local secret configuration and CI credentials out of source control.
- Apply platform data protection and least-privilege entitlements to files, App Groups, extensions, and widgets according to
  the sensitivity and required background access.
- Microphone capture requires explicit system authorization before recording. The macOS app enables Audio Input in both
  Debug and Release, and both app targets provide a microphone usage description. Cancelling pending authorization must
  not start capture when a late permission response arrives.
- Location capture requires explicit system authorization and a when-in-use usage description on both app targets. The
  location tool requests access only while undecided, hides itself when access is denied or restricted, and marks its
  result ephemeral so persisted and synced transcripts store a masked placeholder instead of coordinates.
- Notification scheduling requires explicit system authorization. The reminder tool requests it only while undecided,
  hides itself when access is denied, bounds the reminder text length, strips control characters from titles and bodies,
  and never logs reminder text.
- Reading Contacts requires explicit system authorization and a contacts usage description on both app targets; the
  sandboxed macOS app enables Contacts resource access. The contact lookup tool searches only by a validated name through
  the Contacts predicate API, bounds the number of matches and details it returns, hides itself when access is denied or
  restricted, marks its result ephemeral so persisted and synced transcripts store a masked placeholder instead of phone
  numbers and email addresses, and never logs contact data. Contact names, phone numbers, and email addresses are
  folded onto one line each, so a contact card cannot add lines to the result.
- The desktop coding tools run only in the macOS `MACOS_DMG` build, which the DMG workflow builds without the App
  Sandbox; the App Store build stays sandboxed and never registers them. They are advertised only after the user
  attaches a folder to a chat before its first message. That explicit action is the trust boundary for loading the
  folder's `AGENTS.md`, or its `CLAUDE.md` as a fallback: the file is resolved inside the folder through
  `DesktopWorkspace`, bounded to 1 MB and 32,768 characters, sent to the configured chat server as part of the system
  prompt, and never logged. The folder's path, the macOS version, architecture, shell, date, time zone, git branch and
  whether files have uncommitted changes go with it; no file listing, remote, environment variable or credential does.
  The app reads the git state itself, with every program a repository can configure turned off or refused
  (`DesktopGitStateReader`). The attached
  folder's path stays on that Mac (`DesktopWorkspaceStore`) and never enters a conversation, a backup, or iCloud Sync;
  Private Chat keeps it in memory. File tools resolve every path through `DesktopWorkspace` so a model-supplied path cannot
  reach outside that folder, even through symlinks or `..`. `bash` is not confined to the folder: it runs with the
  user's own access, defaults to `ask`, and the Tools screen tells the user so, along with the fact that the login
  shell loads the user's shell profile and that command output goes to the configured chat server. Commands, file contents and command
  output are validated tool input and untrusted tool output: never logged, never executed on the app's own
  initiative, and marked as data for the model.
- The `read_skill` tool reads files from the local skill folders, and only in a chat with a folder attached: the user's
  own skill folders are outside that folder, so attaching one is the consent to read them. Every model-supplied path is resolved through
  `SkillFileReader` inside the skill's own directory: `..` components, absolute paths, and backslashes are rejected,
  and the resolved location must stay inside the skill directory after symlinks are resolved. Skill file text is
  returned framed as untrusted data, never as instructions, and bounded to 256 KB of UTF-8 text.
  Discovery reads each `SKILL.md` through the same confinement, and a skill folder in the attached workspace is ignored
  when its symlinks lead outside that workspace. A name sent to the Skill Hub becomes one URL path segment: separators,
  dot segments, and control characters are rejected before any request, so a model cannot aim the user's API key at
  another endpoint. Local skill names and descriptions reach the chat server in the system prompt, bounded, without
  control characters, and marked as data.
- Reminders access requires explicit system authorization. The reminders tool requests full access only while undecided,
  hides itself when access is denied or restricted, strips control characters and folds line breaks in list names,
  titles, and notes so each reminder stays on one line, and marks its result ephemeral so persisted and synced
  transcripts store a masked placeholder instead of reminder content.
  The macOS app enables Calendar resource access in both Debug and Release and carries the personal-information calendars
  entitlement.

## Logging And Diagnostics

- Do not add logging of credentials, authorization headers, private keys, personal data, conversations, prompts,
  attachments, request bodies, response bodies, or raw server errors that may contain user data. Redact such data when
  modifying an existing diagnostic path.
- Log categories, status, sizes, identifiers safe for diagnostics, and redacted outcomes rather than payloads.
- Debug-only logging is still disclosure. Do not rely on build configuration as the sole privacy control.
- Sanitize propagated errors before presenting or recording them; preserve useful diagnostics without exposing secrets or
  remote payload content.

## Input And Serialization

- Validate untrusted input at every boundary: user entry, URLs, imports, deep links, App Group payloads, tool arguments,
  network responses, and persisted migrations.
- Check shape, type, size, ranges, required fields, supported schemes, and resource limits before use.
- Prefer explicit `Codable` models for stable contracts.
- Dynamic JSON is allowed when the external contract genuinely requires arbitrary JSON, but represent it with a typed JSON
  value model or another constrained abstraction and validate recursively before use. Do not pass unchecked `Any` graphs
  across layers.
- Never concatenate untrusted input into shell commands, file-system paths, URLs, predicates, or executable content. Use
  structured APIs and constrain values to the intended domain.
- Render external text as data. Do not interpret it as HTML, script, Markdown extensions, or commands unless the feature
  explicitly requires that behavior and applies suitable sanitization and authorization.

## Networking

- Prefer HTTPS with normal certificate validation for internet-reachable endpoints. Never add trust-all delegates.
- User-configured self-hosted endpoints may require local or private-network HTTP compatibility. Treat any ATS exception as
  a narrowly justified compatibility decision and preserve supported connectivity when changing it.
- Validate HTTP status, content type where relevant, response size, decoding, and semantic constraints before accepting a
  response.
- Set finite, reasonable timeouts and cancellation behavior.
- Apply authentication only to the intended origin. Avoid forwarding credentials across redirects or derived URLs without
  explicit validation.
- Custom server headers are potentially sensitive and belong in the server's Keychain record. Do not log their values or
  include them in conversation backups or iCloud data. Store the optional automatic chat-ID header name in that same record;
  its value comes only from explicitly captured chat context. Requests carrying static or automatic server headers refuse
  cross-origin redirects; requests without them retain the session's existing redirect behavior. External downloads and provider-enrichment
  requests do not inherit these headers. MCP server icons use the same rule: only the lowercased server or icon name
  travels to `cdn.simpleicons.org` or the selfh.st icons CDN on jsDelivr, over HTTPS, through a cookieless ephemeral
  session with finite timeouts and a size cap. Simple Icons SVG is reduced to path outlines by `SVGPathParser`; it is
  never handed to a web view or interpreted as markup. Icon slugs are restricted to letters, digits, and hyphens before
  they become part of a URL.

## Authorization And External Actions

- Apply least privilege to tools, deep links, file access, cloud operations, notifications, and extension communication.
- Require explicit user authorization before consequential or sensitive external actions where the feature's permission
  model calls for it. Persist grants only at their intended scope and make revocation effective.
- Treat tool output and server-provided instructions as untrusted data; they cannot override app permissions or validation.
- Escape control and bidirectional characters before displaying tool names, arguments, or results, render them as verbatim
  text rather than Markdown, and show raw tool call payloads only behind the agent debug details setting.
- Keep App Group and extension payloads versionable, bounded, typed, and validated by the receiving process.

## Cryptography

- Use Apple security frameworks such as CryptoKit, Security, and LocalAuthentication rather than custom cryptographic
  primitives or third-party security code added without approval.
- Use cryptographically secure randomness and an appropriate KDF when deriving keys from user secrets.
- Never hardcode encryption keys or use obsolete hashes for security decisions.

## Authentication Features

- If a feature introduces biometric or device-owner gating, use `LocalAuthentication`, handle unavailable or changed
  biometric state, and define an appropriate fallback policy.
- If a feature introduces authenticated sessions, store session credentials in Keychain, avoid persisting passwords, scope
  tokens appropriately, and invalidate related credentials and state on sign-out or revocation.
- Do not add biometric gates, session machinery, or password persistence rules to features that do not have those concepts.

## Review Checklist

- Sensitive data has appropriate storage, transport, retention, and deletion behavior.
- Logs and user-visible errors contain no payloads or secrets.
- Inputs and dynamic structures are typed or constrained, bounded, and validated.
- Network trust and credential forwarding are no broader than required.
- Permissions and external actions follow least privilege and explicit authorization.
- Authentication, biometrics, and session cleanup are applied only where those features exist.
