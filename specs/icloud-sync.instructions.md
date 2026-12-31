---
description: "Use when implementing or changing iCloud synchronization, iCloud Documents storage, conflict resolution, cloud availability, or cloud data management."
---

# iCloud Documents Synchronization Contract

## Scope

Jackfield synchronizes conversations, their text drafts, attachments and folder organization, the user profile, memory items, custom prompt templates, personal
MCP server configurations, and their deletion metadata through the private iCloud Documents container. The contract is file based through `Codable` and
`FileManager`; SwiftData, CloudKit records, third-party databases, and server-side synchronization are outside its scope.

## Data-Safety Guarantees

- Existing local and cloud JSON files are user data and remain readable across compatible upgrades.
- Empty or missing data, unavailable containers, pending downloads, decode failures, and unsupported schemas never imply
  deletion.
- Writes and deletes begin only after all reconciliation inputs and deletion metadata that can affect the decision are
  current and validated.
- Reconciliation is deterministic and idempotent. At most one operation mutates local or cloud state at a time; triggers
  received during a run are coalesced into at most one follow-up run.
- Permanent deletion requires explicit user intent or durable deletion metadata created by that intent.
- A category failure is retained as a partial result and never converted into global success. Most category operations use
  asynchronous file coordination; conversation preflight also retains synchronous snapshot boundaries. Do not introduce
  additional main-actor file work unless the task explicitly changes those boundaries.

## Version 1 Container And Layout

Both app targets use the private ubiquity container `iCloud.wtf.stump.jackfield` with the `CloudDocuments` service.
Neither the developer nor the configured LiteLLM server can access it.

```text
Documents/
  Conversations/<conversation UUID>.json
  ConversationDrafts/<conversation UUID>.json
  Attachments/<conversation UUID>/<attachment file>
  ConversationTombstones/<conversation UUID>.json
  ConversationTombstones.json
  ConversationDeleteAll.json
  ConversationFolders/<folder UUID>.json
  ConversationFolderMemberships/<conversation UUID>.json
  ConversationFolderTombstones/<folder UUID>.json
  ConversationAgentBindings/<conversation UUID>.json
  UserProfile.json
  UserProfileDeletion.json
  PromptTemplates/<template UUID>.json
  PromptTemplateTombstones/<template UUID>.json
  Memory.json
  MemoryTombstones.json
  MCPServerConfigurations.json
  MCPServerTombstones.json
  CloudPurgeMarker.json
  CloudPurgeJournal.json
  SyncManifest.json
```

`ConversationTombstones.json` is the legacy aggregate tombstone file and is merged with per-record tombstones.
`ConversationDeleteAll.json` remains compatible conversation-wide deletion metadata. New user records are never stored in
metadata files. `CloudPurgeMarker.json` is the shared global deletion barrier, and `CloudPurgeJournal.json` records
per-category purge progress; neither is a user record.

## Schema And Serialization

Version 1 is the current schema. A missing `SyncManifest.json` is valid legacy Version 1 and never means that the container
is empty or unsupported. When present, the additive manifest is:

```json
{
  "format": "wtf.stump.jackfield.icloud-sync",
  "schemaVersion": 1,
  "minimumReaderVersion": 1
}
```

Version 1 payload files use the compatible `Codable` models and defaults implemented for conversations, memory, prompt
templates, user profiles, tombstones, and purge metadata. Adding a required field that existing Version 1 readers cannot
decode is an incompatible schema change.

- `format` matches exactly. It names the manifest format, not the app or its container. Never change it once a build has
  been released: existing cloud data would become read-only. Versions are positive,
  `minimumReaderVersion <= schemaVersion`, and mutation is allowed only when `minimumReaderVersion` is supported. Unknown
  fields are ignored.
- A malformed manifest, unknown format, invalid version range, or unsupported minimum reader version makes cloud storage
  read-only for that run: no write, migration, or deletion is allowed.
- An incompatible layout requires a new schema version and explicit tested migration. Migration writes, reads back, and
  validates the new representation before recording completion; replaced or removed files are first preserved in local
  recovery storage, and old cleanup waits for verified synchronization.
- Synchronized JSON uses sorted, pretty-printed keys and ISO 8601 dates. Category data written through `SyncJSONCoding`
  uses the canonical UTC representation with microsecond precision; auxiliary metadata written through the generic cloud
  writer uses `JSONEncoder`'s ISO 8601 strategy. Writes are atomic, coordinated where required, and byte-checked after
  writing. Category flows perform any additional decode verification required by that format.

## Runtime Contract

Persisted `isCloudSyncEnabled` records user intent only. Availability and `CloudSyncStatus` are ephemeral:

| `CloudSyncStatus` | Meaning |
|---|---|
| `disabled` | User intent is off; no synchronization work is active. |
| `checkingAvailability` | Account, container, schema, and initial metadata are being resolved. |
| `idle(lastSuccessfulSyncAt:)` | Intent is enabled and no reconciliation is active; startup may publish it before the current availability preflight completes. |
| `synchronizing` | Serialized reconciliation is running. |
| `waitingForDownloads` | Required ubiquitous items are not current; no writes are allowed. |
| `synchronized(lastSuccessfulSyncAt:)` | Every data category succeeded in the same run. |
| `unavailable` | The account or container is unavailable; user intent may remain enabled. |
| `failed` | A non-pending failure affects the recorded categories. |
| `incomplete` | Categories have mixed pending, unavailable, or failed outcomes; unaffected work is not reported as global success. |

The last successful date and an initial `idle` state are local diagnostic state, not proof of present availability.
Disabling sync cancels pending work and observation without deleting data. Enabling performs availability, schema, and
metadata preflight before any user-data write.

A run that synchronized conversations posts `.conversationDidUpdate` without a chat's id, which tells the history that any
chat may have changed. Only a save that changed one chat and nothing else names it, with `postConversationDidUpdate(_:)`.

## Reconciliation

Each category follows the same safety sequence: resolve the container and schema; gather metadata and request placeholder
downloads; stop without writes if required input is pending; decode local, cloud, and deletion inputs independently; merge
deterministically; persist and verify local then cloud output; and apply deletion only after its metadata is durable.

- Local-only records upload and cloud-only records download unless rejected by durable deletion metadata. An empty side
  contributes no records and never removes records from the other side.
- Conversations are keyed by `Conversation.id`; the newest valid `updatedAt` wins. A tombstone rejects versions not newer
  than its deletion date. Attachments are children of conversations; referenced files are materialized, and unreferenced
  cloud folders are removed only after verified parent reconciliation.
- Composer drafts belong to existing conversations and reconcile by conversation UUID and their own `updatedAt`.
  An explicitly cleared draft retains an empty text revision so an older offline copy cannot reappear. Editing a draft
  does not change the conversation timestamp, history, or attachments. Drafts follow conversation deletion and purge;
  missing draft files in older containers are valid.
- Folder organization is additive within the conversations category. Each folder has `id`, `name`, and `updatedAt`;
  each membership has `conversationId`, an optional `folderId`, and an independent `updatedAt`. Moving a chat or renaming
  a folder does not change the chat payload, timestamp, or attachments. An explicit move to the root persists a nil
  destination, so older assignments cannot reappear. Missing directories are valid legacy input.
- Folder names and memberships reconcile by UUID, newest revision first; different values at the same revision use
  canonical JSON byte order and preserve the loser locally. Folder deletion permanently retires that UUID via a durable
  tombstone (`id`, `deletedAt`); references to unavailable folders display as unfiled and never recreate folders.
  A deleted conversation's membership is removed; a recreated conversation cannot inherit a pre-deletion assignment.
- The folder files participate in the same snapshot, download preflight, coordinated compare-and-apply, metadata
  observation, and purge category as conversations. The conversation delete-all and global purge barriers also reject
  stale folder payloads and memberships; per-folder deletion tombstones remain durable across purge. Local reset removes
  folder state and recovery copies without publishing a cloud tombstone.
  The local organization file is verified inside the conversation transaction for imports and first-save placement.
  Initial placement is provisional locally until reconciliation confirms the chat is new to iCloud. A cloud-existing
  chat keeps its placement (including unfiled) over a stale first-save retry; an explicit subsequent move is a normal
  membership edit. The provisional marker is neither synchronized nor exported.
- Agent context bindings are one additive record category within conversations, in
  `ConversationAgentBindings/<conversation UUID>.json`. Each current binding carries `conversationId`, the added A2A
  agent's **local** `agentID`, an optional `contextID` (nil before the first answer names one), an optional
  `lastTaskID`, an optional card URL that finds the agent on a device that added it independently, and its own
  `updatedAt`. A2A writers leave `sessionID` and `signInID` nil. The legacy kagent shape may
  carry a session id and the kagent server/principal sign-in; the migration advances the binding's revision,
  moves the session id to `contextID` when no context is present, and clears both legacy fields. No sign-in is exported.
  Bindings reconcile by conversation UUID, newest revision first; different values at the same revision use canonical
  JSON byte order and preserve the loser locally. A deleted conversation's binding stays behind as the tombstone of its
  agent context: the recents reconcile skips a context a binding names, so a deleted chat does not come back on the
  next reload while the agent still lists the context, on every device. Bindings are keyed by conversation id, so a
  surviving one names the conversation it was written for and never inherits a recreated one. Binding files participate
  in the same snapshot, download preflight,
  coordinated compare-and-apply, metadata observation, and purge category as conversations, and the delete-all and purge
  barriers reject stale binding payloads. The binding file is one of the items a `ConversationLocalTransaction`
  rollback restores. Local reset removes the local binding file without publishing a cloud tombstone. Missing
  directories are valid legacy input. An older build that rewrites only the conversation cannot discard the binding.
- A conversation with an A2A target stores `modelId` as `a2a:<local agent id>`. A model with an explicit server
  identity stores it in the reserved `server:<base64url(server id)>:<model id>` form and in optional `serverId`; nil
  continues to mean the primary server. These additive forms remain schema Version 1: readers that ignore `serverId`
  retain the reserved model id and therefore cannot accidentally route the chat to an ordinary model. Device-model
  suffixes and catalog escaping are unchanged. `ConversationAgentTargetMigration.json` is a local, unsynchronized,
  unexported completion marker. Each store migrates its kagent records on every read, so a record that syncs in after
  an earlier pass found the store empty is migrated when it arrives; a migrated record keeps the revision it was
  written with plus the smallest tie-break, so an edit made on another device after the record still wins.
  No empty category or absent marker means deletion.
- Memory is merged by `MemoryItem.id`, and custom templates by `PromptTemplate.id`, using their modification values and
  durable per-item deletion metadata. Built-in templates are not cloud user data.
- Personal MCP servers are merged by server `id`, using `updatedAt` and durable per-server deletion metadata. Transport,
  authentication, and icon preferences travel inside the configuration payload; both icon fields are optional so payloads
  written by releases that lack them still decode; server credentials stay in the Keychain and
  never sync. Each device removes its own credentials when a server deletion reaches it.
- The profile is a singleton resolved by modification metadata and `UserProfileDeletion.json`. Unsafe automatic choices
  remain conflicts.
- Equal modification values with different content are deterministic conflicts; the losing valid representation is
  preserved in local recovery storage before replacement.

## Tombstones And Purge

- Individual deletion stores durable metadata before removing payloads. Tombstones merge by newest deletion date and are
  retained so offline devices cannot resurrect stale records.
- Delete-all stores `CloudPurgeMarker.json` before deleting any category and journals per-category completion for safe,
  resumable cleanup. The marker rejects records whose modification value is not newer than `deletedAt`; later records can
  synchronize normally.
- Deletion is idempotent. An absent payload is success only when the required deletion metadata exists. Metadata is not an
  independently deletable user record.
- Partial purge failures preserve the marker and unfinished categories for retry; they never report complete deletion.

## Availability, Recovery, And Privacy

- Availability requires a current ubiquity identity and resolvable container URL. Identity changes and app activation
  invalidate the snapshot and require a new preflight.
- Metadata observation exists only while intent is enabled and the container is available. It establishes an initial
  baseline; events are debounced and coalesced, and idempotent comparison prevents write feedback loops.
- Errors distinguish unavailable account/container, pending downloads, unsupported schema, invalid data, coordinated file
  access failure, insufficient storage, and partial category failure. Later metadata, lifecycle, or user triggers can start
  another reconciliation; disabling sync cancels pending work.
- A local change to several conversation files is one `ConversationLocalTransaction`. It names every file it will write or
  remove, bindings and pending bases included, before it changes any; `ConversationStorage+TransactionPaths` holds those
  lists. Only the named files are copied, and files that do not exist yet are recorded so a rollback removes them. A
  synchronization names the files whose bytes differ from its output. Delete-all and a purge name the whole store.
- An interrupted transaction is rolled back before the next storage operation. Its manifest carries a `version`; one
  without it was written by an earlier app and must stay recoverable. A missing copy of a file the manifest calls saved,
  or an unknown version, stops recovery before a live file changes. Never reuse the unversioned keys (`itemNames`,
  `attachmentPaths`): an older app must fail to read a newer manifest instead of restoring from it.
- A valid losing or replaced representation is preserved in local recovery storage. Corrupt recognized JSON is preserved
  and reported; unrelated or unrecognized files may be ignored. Recovery never uploads unvalidated data.
- Logs never contain raw paths, profile or memory content, conversation content, or attachment content.

## Certification

Changes to synchronization behavior require:

- Unit coverage against an injectable temporary cloud root.
- Deterministic two-device coverage with separate local roots and one shared cloud root.
- Cases for local-only, cloud-only, equal, divergent, pending, unavailable, corrupt, deleted, partial, and repeated inputs.
- iOS verification and a macOS build for shared synchronization changes; add platform-specific tests when a suitable test
  target exists.
- Manual two-installation validation with a test iCloud account when changing placeholder, metadata-query, identity, or
  other behavior that the local harness cannot reproduce faithfully.
