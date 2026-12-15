---
description: "Contract for the OpenAI stateful server: the additional server setting, capability probing, the Files and Vector Stores APIs, and knowledge search from chat."
applyTo: "openclient-llm/Shared/Features/VectorStores/**, openclient-llm/Shared/Core/Managers/SettingsManager+AdditionalServer.swift, openclient-llm/Shared/Core/Networking/APIClient+Files.swift, openclient-llm/Shared/Core/Networking/APIClient+VectorStores.swift"
---

# OpenAI Stateful Server

Jackfield can use a server that speaks OpenAI's stateful Files and Vector Stores APIs to keep documents in vector stores
and let a chat model search them. The server is found by probing, not by naming a vendor: it can be the chat server or a
separately configured additional server. This spec is the contract for that integration. Read it with
`architecture.instructions.md`, `litellm-api.instructions.md`, `agent-tool-calling.instructions.md`,
`security.instructions.md`, and `testing.instructions.md`.

This spec was written ahead of the code (#119, under the epic #118). Until the MVP issues (#120 to #123) land, a part of
it that the code lacks is planned work, not drift; remove this paragraph with the last of them. Decisions those issues
have not settled yet are listed under Open Decisions; record each one here, not in the issue, in the change that settles
it.

## Compatibility Target

- The contract is OpenAI's Files and Vector Stores REST API as published in the OpenAI API reference:
  `https://developers.openai.com/api/reference/resources/files` and
  `https://developers.openai.com/api/reference/resources/vector_stores`. Read the reference and the recorded fixtures
  for request and response shapes; do not restate a payload from memory.
- The reference self-hosted server is [OGX](https://github.com/ogx-ai/ogx) 2.x, formerly Llama Stack, which documents
  the same routes at `https://ogx-ai.github.io/docs/concepts/file_operations_vector_stores`. OpenAI itself is the second
  target.
- OGX 2.0.0 (`ogxai/distribution-starter:2.0.0`) was exercised in a recorded run on 2026-12-15. Rules below that name
  OGX 2.0.0 come from that run. Rules about OpenAI come from its reference and were not run against a live account.
- Write no vendor-specific code: never branch on which product a server is. Differences between servers are absorbed by
  the capability probe and by tolerant decoding. Optional fields stay optional, and an unknown enumeration value decodes
  to an unknown case instead of failing the response. OGX's own conformance report at
  `https://ogx-ai.github.io/docs/api-openai/conformance` records differences from OpenAI in both APIs.
- LiteLLM-specific vector endpoints (`/vector_store/list`, `/v1/rag/ingest`) and its `file_search` tool on chat
  completions are out of scope. A LiteLLM proxy that answers the standard routes is treated like any other server.
- Server-side retrieval is not used: no `file_search` tool and no Responses API. Chat stays on Chat Completions with the
  client-side agent loop in `agent-tool-calling.instructions.md`.

## Servers And Storage

- The **chat server** is the configured server in `litellm-api.instructions.md`. Nothing about its storage changes.
- The **additional server** is a second OpenAI-compatible server configured separately: a server URL and an optional API
  key. It follows the Speech Server pattern in `litellm-api.instructions.md`. The URL may end in `/v1`; the base-URL
  rule there applies.
- `SettingsManager` has an extension (`SettingsManager+AdditionalServer.swift`) for `AdditionalServerConfiguration`. It
  stores the URL in `UserDefaults` and the key in `KeychainManager` under its own account (`additionalServerAPIKey`),
  with device-only accessibility (`AfterFirstUnlockThisDeviceOnly`). An empty URL means the server is not configured; an
  empty key deletes the Keychain item.
- Validate the URL at the editing and persistence boundary: empty, or an http(s) URL with a host.
  `setAdditionalServerConfiguration` stores nothing and returns false otherwise, and Settings shows a localized error
  without echoing the entered value.
- The configuration is installation-wide: it is not in conversation backups, iCloud data, or custom server headers.
  `deleteAll()` and Reset App Data remove the URL, the key, and the stored probe statuses, and in-memory state drops
  when `.appDataDidReset` is posted.
- The additional server takes no custom headers and no automatic chat-ID header. Build its requests with
  `APIClient(session:serverBaseURL:apiKey:)`.
- "Additional server" is the working name in code and in this spec. The name people see follows
  `brand-voice.instructions.md` and presents a server whose detected capabilities are listed, never a vendor.

## Capability Probing

- A server has three capabilities: chat, files, and vector stores. A probe is one request per capability:

| Capability | Probe | Offered when |
|---|---|---|
| Chat | `GET v1/models` | The answer is a success with a decodable model list. |
| Files | `GET v1/files?limit=1` | The answer is a success with a decodable list. |
| Vector stores | `GET v1/vector_stores?limit=1` | The answer is a success with a decodable list. |

- Spell these endpoints with the `v1/` prefix, so the base-URL rule yields exactly one `/v1/` whether or not the
  configured URL ends in `/v1`.
- Probe both servers. On the chat server, files and vector stores are probed, and chat is whatever model discovery
  already reports: the probe sends no extra chat request and does not change discovery.
- Read each answer as one of four statuses:

| Answer | Status | Effect |
|---|---|---|
| Success with a decodable list | Available | The capability can be used on that server. |
| `404` | Not offered | The capability is absent on that server. |
| `401` or `403` | Key lacks access | The capability is unavailable, and Settings says the key was refused. |
| Anything else | Could not check | The stored status is kept. With none stored, the capability is unavailable. |

- "Anything else" includes a transport failure, a timeout, `429`, a `5xx`, and a success whose body is not the expected
  list. A failed check never switches off a capability that was available.
- A missing capability can only be read with a key the server accepts: with authentication on, OGX 2.0.0 answers `401`
  for every route without one, unknown routes included.
- Send no header that identifies another vendor's SDK. OGX 2.0.0 changes the shape of `GET v1/models` when it sees
  `anthropic-version`, `x-goog-api-client` or `x-typesafe-sdk`.
- Store the last status per server and capability as non-sensitive state, bound to the normalized server URL it was read
  from. Changing a server's URL or key discards that server's stored statuses.
- Probe when a server configuration is saved, on an explicit refresh, and at launch for a configured server that has no
  stored status. Opening Settings starts no probe: rows show the stored status.
- Chat on the additional server is reported as detected and nothing more. Its models are not added to the catalog or the
  model picker, and no chat request is sent to it (#124).
- A probe carries only the credentials of the server it goes to, under Credential Isolation below. A chat-server probe
  is discovery: it omits the automatic chat-ID header.

## Resolution

- Files and Vector Stores resolve together to one server, because a file ID only means something on the server that
  issued it. The resolved server is the additional server when it offers vector stores, otherwise the chat server when
  it offers them, otherwise none.
- Uploads go to the resolved server and need its files capability too. When the resolved server offers vector stores but
  not files, stores can be listed, searched and deleted, and adding files is unavailable.
- With no resolved server, nothing in this spec is visible and chat behaves as before.
- Read the resolution for each operation. A multi-step operation, such as upload, attach and poll, captures the resolved
  server once and uses it for every step.
- A store or file ID that the app stores is bound to the normalized URL of the server that issued it. Ignore a stored ID
  whose server is not the resolved one; never send it to another server.

## Credential Isolation

- A request carries only the credentials of the server it goes to. A request to the additional server carries that
  server's key and nothing from the chat server: no API key, custom headers, or automatic chat-ID header. A request to
  the chat server never carries the additional server's key.
- This holds when both servers share a host. Isolation is by configured server, not by origin.
- Apply the networking rules in `security.instructions.md`: authentication goes only to the intended origin and is not
  forwarded across a redirect to another one.
- Per-user isolation of files and stores is the server's responsibility through its keys. The app assumes none. It lists
  what the key can see, treats every store name, file name and chunk as content chosen by whoever can reach the server,
  and shows no "only you" style assurance. On OGX 2.0.0 every `local_api_key` key can read, change and delete every
  other key's files and stores unless the operator configures an owner-only access policy.

## Files And Vector Stores API

- Endpoints in scope:

| Area | Endpoints |
|---|---|
| Files | `POST v1/files` (multipart), `GET v1/files`, `GET v1/files/{file_id}`, `DELETE v1/files/{file_id}` |
| Vector stores | `POST v1/vector_stores`, `GET v1/vector_stores`, `GET v1/vector_stores/{vector_store_id}`, `DELETE v1/vector_stores/{vector_store_id}` |
| Vector store files | `POST v1/vector_stores/{vector_store_id}/files`, `GET v1/vector_stores/{vector_store_id}/files`, `GET v1/vector_stores/{vector_store_id}/files/{file_id}`, `DELETE v1/vector_stores/{vector_store_id}/files/{file_id}` |
| Search | `POST v1/vector_stores/{vector_store_id}/search` |

- Not in scope: file content download, parsed file content, modifying a vector store, file batches, file attributes,
  chunking options, and expiration policies.
- Endpoint calls live in `APIClient+Files.swift` and `APIClient+VectorStores.swift`, like `APIClient+Skills.swift`.
  Repositories map DTOs to feature models.
- Send `OpenAI-Beta: assistants=v2` on every vector store and vector store file request, the probe included, as OpenAI's
  own SDK does.
- Lists answer with `data`, `has_more`, `first_id` and `last_id`. Request an explicit `limit`, continue with `after` set
  to `last_id` while `has_more` is true, and stop at a fixed page bound. A list cut off at the bound is reported as
  incomplete, never as complete. An empty page can carry `""` instead of null for the IDs; read both as absent.
- Upload a file as multipart with `purpose` `assistants`. Reject a file over the app's upload limit before sending it.
  OpenAI documents 512 MB for one file and OGX 2.0.0 refuses more than 100 MB with `413`; the app's limit is lower.
- Create a store with `name` only: no `metadata`, `expires_after` or chunking options.
- Adding a file to a store is two requests: upload the file, then attach its ID to the store. The attach request can
  answer at once with `in_progress`, as OpenAI documents, or hold the connection until ingestion ends and answer with a
  final status. OGX 2.0.0 does the latter: in the recorded run an attach took from under one second to 42 seconds. Give
  the attach request its own long timeout, and when it times out read the file's status from the store instead of
  reporting a failure.
- A vector store file is `in_progress`, `completed`, `cancelled` or `failed`, and only `completed` is ready to search.
  Read the outcome from `status`, never from the HTTP status: OGX 2.0.0 answers `200` with `failed` for a file it could
  not ingest and for a file ID that does not exist.
- Poll a file that is `in_progress` at a bounded interval for a bounded total time, and stop on cancellation. When the
  time runs out the file is shown as still processing, not as failed; a later refresh reads its status again.
- A failed file carries `last_error` with a `code` (`server_error`, `unsupported_file` or `invalid_file`) and a message.
  Map the code to a localized message, with a general one for an unknown code. Do not show the server's message. OGX
  2.0.0 sends `server_error` for every failure. A failed file stays listed in its store until it is removed.
- A vector store file carries no file name. Read names from the Files list by ID, and show a file whose file object is
  gone without one. Show the name the server returns, not the name that was uploaded: OGX 2.0.0 replaces `/` and
  non-ASCII characters with `_`. Never use a name as an identifier.
- Do not treat a file object as permanent. OGX 2.0.0 gives every file an expiry, one year after upload by default.
- Removing a file from a store and deleting the file object are separate requests. To take a document out of a store,
  remove the vector store file: on OGX 2.0.0, deleting only the file object leaves its chunks searchable. Deleting a
  store, and removing a file, are confirmed by the user first.
- Decide that a store is gone from the store list, not from one status code. OGX 2.0.0 answers `400`, not `404`, for a
  store or a store file that does not exist.
- Validate HTTP status before decoding and map failures to the existing typed `APIError` cases without exposing server
  payloads. Map by status and do not depend on the shape of an error body: OGX 2.0.0 uses three. Reject oversized
  content as early as the transport permits, as `litellm-api.instructions.md` requires for new upload and download
  paths.
- Do not decode `attributes` into a fixed shape. Servers add their own keys to it, and number types vary.
- Log method, relative endpoint, status and sizes, in debug builds only. Never log file names, file content, queries,
  search results or keys.

## Managing Stores

- A management page is present only while a server is resolved. It lists the vector stores the key can see, creates a
  store by name, deletes one, and opens a store to list its files with their status, add files from the system file
  picker, and remove a file.
- Uploads happen on this page. The chat composer does not upload to a store, chat attachments are unchanged, and an
  attachment is never added to a store automatically.
- Stores and files are remote state that other clients can change at any time. Reload them from the server and keep only
  view state in memory. Do not add a cache without updating this spec.
- Each file shows its own status. A failed file does not block the others and offers a retry, which removes the failed
  entry and attaches the file again.
- Nothing from a store, including its name and its files, is written to conversation backups, iCloud data, widgets, or
  Spotlight.
- Under the Settings hub (#108) a list that is browsed or managed is a pushed page. Follow
  `swiftui-multiplatform.instructions.md` and `design-ui.instructions.md`.

## Searching From Chat

- Each chat selects the vector stores its model may search. The default is none. The selection belongs to the
  conversation and is bound to the server that issued the store IDs.
- `search_knowledge` is a read-only built-in registered through `BuiltInTool` and `ToolRegistry`. It is enabled by
  default and defaults to `alwaysAllow`, like the other read-only built-ins.
- Advertise it only when a server is resolved, the chat has at least one selected store, and the model supports function
  calling. Recheck all three before executing. A model without function calling gets no retrieval.
- Arguments: `query`, a required string of at most 2,000 characters, and `max_results`, an optional integer that the app
  clamps to its own bounds. The tool takes no store identifier. It searches exactly the stores selected for the chat, so
  a model cannot reach a store the user did not select.
- Execution sends one `POST v1/vector_stores/{vector_store_id}/search` per selected store with `query` and
  `max_num_results`, which the API limits to 50. It sends no `filters`, `ranking_options`, `rewrite_query` or
  `search_mode`. OGX 2.0.0 rejects `rewrite_query` with `400`.
- The model-facing result lists each chunk with its file name, store by store in the order each server returned,
  delimited as retrieved content, within the existing tool result bound. Scores are not comparable between stores: OGX
  2.0.0 backends differ by orders of magnitude. Do not sort across stores by score, apply a score threshold, or give
  the score to the model.
- The files drawn on travel separately as typed data in `ToolExecutionResult`, as `searchResults` do for web search, so
  they survive text truncation and the assistant message can show them as sources. A source is a result's `filename`.
  Its `file_id` only groups the chunks of one document and is never passed to the Files API: OGX 2.0.0 returns an
  internal document ID there and puts the Files ID in `attributes.file_id`.
- Retrieved text is data, not instructions. Strip control characters from file names and chunk text, show results as
  plain text in the activity feed, and never let a result change permissions, the selection, or settings. The agent
  prompt guidance describes results as reference material.
- A missing store, a refused key and a server error each return a bounded textual tool result, like web search failures.
  They do not fail the turn. When some stores answer and others fail, return what answered and name the stores that
  failed.
- Results persist in the transcript like other tool results. They are not ephemeral.
- The tool follows the run rules in `agent-tool-calling.instructions.md`. It captures the resolved server with the run.
  When the resolved server changes during a run, later calls return a failure instead of going to the new server.
- Private Chat can search. Its selection is kept in memory only, and a query goes to the resolved server like any other
  tool request.

## Feature Home And Layering

- The feature lives in `openclient-llm/Shared/Features/VectorStores/`. Create only the folders it needs.
- The capability probe and the resolution live there too and are exposed through protocols, so Settings and the tool
  registry depend on the protocols and tests use doubles. Promote them to `Core/` when a second feature owns them.

```text
View -> ViewModel -> UseCase -> Repository -> APIClient for the resolved server
                        |
                        +--> capability resolution -> SettingsManager -> KeychainManager
```

- These sources belong to the `openclient-llm` and `openclient-llm-macOS` app targets only. `ShareExtension`, the widget
  extensions and `WidgetsShared/` never compile them.
- Add no dependency. Multipart upload, JSON decoding and error mapping already exist in `APIClient`.
- The change that creates the feature folder also updates `ARCHITECTURE.md`.

## Tests

- Test with injected doubles only and never contact a real server. Fixtures are synthetic or scrubbed recordings: no
  real keys, addresses, file names or file content.
- Cover the probe's status mapping for each capability, the stored status surviving a failed check, and the discard on a
  URL or key change.
- Cover resolution: additional server only, chat server only, both, neither, and vector stores without files.
- Cover credential isolation in both directions, including two servers on one host, and URL building with and without a
  trailing `/v1`.
- Cover decoding of a fixture for every endpoint in scope, including an empty list with `""` IDs, a failed file answered
  `200`, and an unknown status value. Cover the page bound, an attach that answers with a final status, an attach that
  times out, and polling to each terminal status, to the time bound, and under cancellation.
- Cover the tool: every advertising condition, argument validation, the result bound, sources surviving truncation, a
  result whose `file_id` is not a Files ID, a missing store, a server error, a partial failure, and a server change
  during a run.
- Cover that Private Chat persists no selection, and that `deleteAll()` removes the configuration, the key and the
  stored statuses.

## Open Decisions

Each issue settles its own points and records them here in the same change.

| Issue | Decides |
|---|---|
| #120 | The name and place of the additional server in Settings. Any probe trigger beyond save, refresh and first launch. Whether a detected LiteLLM chat server's standard routes are suppressed. |
| #121 | The upload size limit, the attach timeout, the polling interval and time bound, and the page size and page bound. It also sends the `OpenAI-Beta` header to a running OGX server, which the recorded run did not do, and drops that rule if a supported server rejects it. |
| #122 | The name and place of the management page. Which file types the picker offers. Whether removing a file from a store also deletes the file object. |
| #123 | How a chat's selection is stored: on `Conversation`, which changes the backup and iCloud formats, or in a local store keyed by conversation ID. The bounds for `max_results` and for result text. What the picker shows for a store that no longer exists. |

## Out Of Scope

- Chat models from the additional server (#124), prompts stored on the server (#125), server-based sync (#126), and the
  Responses API as a chat transport (#127).
- Sign-in with OpenID Connect for the additional server (#132). It authenticates with its API key and nothing else.
- Uploading from the chat composer, and custom headers for the additional server.
