---
description: "Use when changing OpenAI-compatible or LiteLLM networking, model discovery, chat/SSE transport, images, MCP endpoints, health checks, or network logging."
---

# LiteLLM API

## Configuration And Layering

- Build API URLs in one place, `APIClient.endpointURL(baseURL:endpoint:)`, by appending each repository's endpoint path to
  the user-configured server base URL. The current endpoint set mixes OpenAI-compatible paths such as `models` with LiteLLM
  paths such as `v1/search/tools`; preserve those spellings and test base-path behavior when changing URL construction.
  When the trimmed base URL, without trailing slashes, ends in `/v1` (case-insensitive) and the endpoint begins with `v1/`,
  the final URL contains exactly one `/v1/`: append the rest of the endpoint to the base URL. This covers `v1/audio/*`,
  `v1/memory`, `v1/skills`, `v1/search/*`, and `v1/mcp/server`. Every other base URL keeps plain path appending byte for
  byte, including JSON and multipart requests and requests with query items. Add `Authorization: Bearer <key>` only when the
  Keychain value is nonempty; never hardcode credentials.
- Building a chat request never blocks the main actor: `ChatRepository.makeCompletionMessages` reads files, encodes images
  and extracts document text in a `@concurrent` function, and `APIClient` encodes every JSON body in another. Settings are
  read before the body is encoded, so one request never mixes two configurations. Cancelling while a request is being
  built sends nothing.
- `ChatRepositoryFactory` gives each repository an `AttachmentPartCache`, so the rounds of a turn read and encode an
  attachment once. The cache holds at most 64 MiB of encoded text and ends with the turn's repository; attachments beyond
  the limit are read again each round. A file that changes or disappears after its first round keeps the content the turn
  first sent. A file that cannot be read is left out of that round and tried again in the next one.
- `APIClient` owns HTTP construction, decoding, SSE transport, multipart uploads, downloads, and typed `APIError` mapping.
  Repositories map endpoint DTOs, UseCases apply business rules, and ViewModels coordinate them.
- `APIClient` decodes every complete JSON reply in a `@concurrent` function, and generated images and sandbox files are
  base64-decoded away from the main actor. Views and view models receive bytes that are ready to use.
- Use `.convertFromSnakeCase` for API response decoding. Keep request models `Encodable` and transport values `Sendable`.
- Use a captured endpoint/key pair for operations whose authorization scope must not change in flight, including MCP and
  delegated image work. Capture the custom headers with that pair. Ordinary clients may read current settings per request.

## Custom Server Headers

- Settings > Server > Advanced edits an ordered list of custom HTTP header names and values. Store it with the endpoint
  and API key in the existing Keychain configuration record. Older records without headers decode as an empty list.
- Apply headers centrally to configured-server JSON, SSE, multipart, and raw-data requests, and explicitly to connection
  and LiteLLM health checks. Test Connection uses the unsaved server draft. Captured clients retain captured header values.
- Header names are ASCII HTTP tokens, unique case-insensitively, and at most 256 UTF-8 bytes. Values may be empty but must
  contain no control characters or line breaks and at most 8,192 UTF-8 bytes. Allow at most 32 headers and 65,536 combined
  name/value bytes.
- Reserve Authorization, Proxy-Authorization, Host, Content-Type, Content-Length, Connection, Transfer-Encoding, Trailer,
  TE, and Upgrade for the app or transport. User-Agent and provider-specific headers remain configurable.
- Validate at editing, persistence, and request construction boundaries; surface localized errors without header values.
- Custom headers are literal values shared by the configured server's requests. Changes to effective header names/values
  invalidate the existing authorization scope, like API-key changes; row identities, order, and name capitalization alone
  do not invalidate it.
- Requests carrying custom server headers, including connection/health checks, follow same-origin redirects only, including
  matching scheme and effective port. Requests without custom headers retain the session's existing redirect behavior.
  Capture the redirect policy with the request's header values so later settings changes cannot alter an in-flight policy.
  External downloads, browsing, and separate provider-enrichment URLs do not inherit server headers.

## Automatic Chat ID Header

- Advanced Server Settings offers a separate, disabled-by-default Send Chat ID option above static headers. The user supplies
  only a header name; store it as optional `chatIDHeaderName` in the same Keychain record. Missing or nil means disabled.
  Older stored records remain compatible, and legacy server/credential setters preserve this option.
- When the LiteLLM health check detects LiteLLM and no automatic header name is configured, enable the option
  automatically with the header name `x-litellm-session-id`, the only name LiteLLM respects for session identity, and
  persist the enablement with the current server configuration so chat clients carry it without a manual Save.
  Onboarding applies the same auto-enablement when its health check detects LiteLLM. Keep a user-configured name
  unchanged.
- Reuse the existing conversation UUID, or its existing pending session UUID before persistence and for Private Chat.
  Sending, regenerating, editing/resending, and reopening a conversation retain its ID; new chats and forks use their own
  existing IDs. Do not generate substitute IDs for requests without a conversation.
- Capture the chat ID explicitly at the chat orchestration boundary and retain it in each client. Include it in regular
  and agent completions, compaction, web search and MCP execution, delegated image analysis/generation/editing, direct image
  work, and chat transcription/speech. Do not resolve identity from the currently selected chat during request construction.
- Model listing/enrichment, tool discovery, connection/health checks, standalone audio screens, and external downloads have
  no chat context and omit the automatic header. Static headers retain their existing behavior.
- Apply the same token, reserved-name, and name-length rules as static headers; reject case-insensitive collisions with
  static names. An enabled empty name is invalid. Count the automatic header and its 36-byte UUID toward combined limits.
- Enabling, disabling, or renaming the automatic header invalidates the MCP authorization scope; capitalization-only edits
  and the actual per-chat UUID do not. Requests carrying it use the same same-origin-only redirect policy as static headers.

## OpenAI-Compatible Endpoints

- `GET /models` is the required model catalog endpoint.
- `POST /chat/completions` serves ordinary streaming chat, streaming text/vision agent rounds, and non-streaming calls
  including native image-generation agent rounds.
- Streaming requests use SSE data events and terminate on `[DONE]`. Accept `data:` with or without one following space,
  join multiple data fields with newlines, and dispatch only at a blank-line event boundary. Support LF, CRLF, and CR line
  endings and an initial UTF-8 BOM; ignore comments and other fields. Discard an unfinished event at EOF. Decode content,
  reasoning, usage, and native image deltas without retaining raw chunks after processing.
- Read, parse and decode a streamed reply away from the main actor: `APIClient.receiveEvents` and the two stream readers
  of `ChatRepository` are `@concurrent`. The main actor only receives typed values.
- Agent requests send OpenAI-compatible `tools`, `tool_choice: "auto"`, assistant `tool_calls`, and `role: "tool"`
  messages as specified in `agent-tool-calling.instructions.md`.
- Agent streaming requests include usage reporting. Accumulate optional tool-call identity/name/argument deltas by index;
  the response DTO for a complete tool call must not be used to decode an individual delta. Read trailing usage chunks with
  empty choices. Require a terminal choice and successful transport completion before returning an assembled response.
- Fail malformed agent chunks instead of skipping them; dropped argument fragments must not change an executed tool call.
  Do not expose raw payloads in errors or automatically resend a failed streaming completion.
- Notify the agent when the selected choice first contains decoded tool-call deltas, before validating those calls. Stop
  publishing text and reasoning for that round, while still accumulating and validating its full response.
- Token usage carries an optional client-measured `generationSeconds`, and the token count label under an assistant
  response appends the completion tokens per second (for example `110 tok/s`) when it is available. Streaming
  completions time from the first content or reasoning delta to the usage chunk; buffered completions and agent rounds
  without visible deltas time the whole request. Agent turns sum generation time across rounds and attribute each round
  its delta. Omit the rate when there is no usage, no measured time, or no completion tokens; never derive it from
  server timings. The field is omitted from persisted and exported usage when unmeasured, and older data decodes without
  it. It is display-only and never affects cost or context calculations.
- Multimodal input uses `image_url` content parts with base64 data URLs after the attachment preparation and size checks.
  PDFs remain text extraction inputs.
- Historical assistant images must not become `image_url` parts in assistant content: the base Chat Completions contract
  accepts images as user input. At request serialization, keep assistant text and tool transcripts in their original roles
  and include those images, with their canonical attachment UUIDs and assistant-origin context, in the next user message.
  If no user follows, append one context-only user message after the completed transcript. Never interrupt a tool-call/result
  block or mutate persisted history. Use the same projection for regular, agent, streaming, and buffered completions.

## Chat Model Configuration

- Settings > Models > Chat stores an optional global block of temperature, max tokens, top P, and context window in local
  `UserDefaults`. These defaults are installation-wide and are not part of conversation backups or iCloud
  synchronization.
- A conversation with any custom model parameter or context window uses its entire own block. Otherwise it uses the global
  block. Never merge individual fields or copy global values into persisted conversation overrides. Resetting all chat
  options restores global inheritance; resetting global options restores the unconfigured defaults.
- Sending, regenerating, and editing/resending capture the selected block for the whole turn, including agent rounds and
  preflight compaction. Global changes affect subsequent turns, not an active turn. Private Chat uses the same selection
  without persisting conversation overrides.
- Omit unset generation parameters and retain the existing model output cap. An unset context window falls back to model
  metadata. Context usage, request budgeting, and compaction use the same effective window; stale-conversation checks
  compare the captured conversation overrides, independently of the global block.
- Apply defaults at the chat orchestration boundary. Auxiliary summarization and delegated specialist requests retain their
  own parameters; dedicated image generation retains its existing request contract.

## LiteLLM Enrichment And Fallback

- `GET /model/info` is optional LiteLLM enrichment for capabilities, provider, mode, context/output limits, pricing, and
  supported output modalities. Match enrichment to `/models` by model ID.
- Prefer a nonempty `model_info.litellm_provider`. Otherwise, use only a recognized outer `litellm_params.model`
  prefix for provider identity (for example, `lm_studio/mistral/...` identifies LM Studio).
- In Models, `realtime` entries appear in a separate Realtime section when available. On load and refresh, retain the
  saved Realtime selection if eligible, otherwise select and save the first available Realtime model. This local default
  is independent of chat, STT (`audio_transcription`), and TTS (`audio_speech`) and does not enable a realtime transport.
- If `/model/info` is missing, fails, or is empty, keep `/models` usable. Treat capabilities, limits, pricing, and usage as
  optional; conversations may use a manually configured context window.
- When enrichment is unavailable, attempt Ollama `/api/show` capability enrichment from the server root without making
  that endpoint a prerequisite for chat.
- `supported_output_modalities` containing `image` adds `.imageGeneration` without changing model mode. Vision does not
  imply image generation, and absent metadata does not imply either capability.
- `ollama_chat/<model>` uses Ollama's structured chat tool-call transport and may retain `.functionCalling`.
  `ollama/<model>` uses legacy generate/JSON emulation; remove `.functionCalling` and
  `.parallelFunctionCalling` from that route even when metadata advertises them.

## Model Catalog Sharing

- `ModelCatalogStore` keeps one catalog in memory, for one server base URL and MCP authorization scope, and every screen
  reads it through `FetchModelsUseCase`. It is never written to disk. Changing the server, its key or its headers changes
  the scope, so a catalog read before the change is neither shown nor kept for the new configuration.
- Requests for the same server and scope share the one under way. The store owns that request: a caller that is cancelled
  returns at once and leaves it running for the others. Without a readable scope nothing is shared or kept.
- Request `/models` and `/model/info` in parallel. When enrichment falls back to Ollama `/api/show`, report the catalog as
  usable first and complete it afterwards, unless a complete catalog is already known.
- The stored catalog has no manual capabilities; they are applied each time it is read.
- A model chat with messages is shown at once, with the last known catalog or without one, and the server's answer is
  merged into it. A chat without messages waits for the first catalog. While the answer is pending, a saved or default
  model that is missing from the last known catalog stays unresolved instead of being replaced by another model.
- Send stays disabled until a model is resolved, and the composer says why. A failed refresh keeps the last known catalog.

## Manual Model Capabilities

- Model details can replace automatic capabilities with a complete manual selection, including an empty selection.
  `LLMModel` retains detected capabilities separately; its effective capabilities use the override when present.
- Apply overrides after all catalog enrichment, including LiteLLM and Ollama. Automatic detection and its route filters
  remain the default; an explicit manual selection takes precedence over their detected capability set.
- Store overrides locally through `SettingsManager` in `UserDefaults`, keyed by normalized server base URL (including its
  path) and exact model ID. Hash the compound storage key rather than persisting the endpoint in preference keys. A missing
  entry means automatic detection; an empty array means a manual selection with no optional capabilities.
- Overrides survive catalog refreshes and server switches. Restoring automatic detection removes that model's override;
  deleting all app data removes every override. They are not conversation data, backups, or iCloud-synchronized settings.
- Saving updates only the Settings > Models pages' in-memory catalog and specialist selectors. Open chats keep their loaded models;
  subsequent catalog loads apply the saved override. Do not broadcast changes or refresh open chats.
- Manual capabilities do not change model mode, provider, limits, prices, or transports. Vision, function calling, and image
  generation reuse their existing capability-dependent behavior. Other capability flags retain their informational role.
  Dedicated image models remain generators by mode even without an image-generation capability flag.

## Native And Dedicated Images

- A chat or completion model with `.imageGeneration` remains on `POST /chat/completions` and requests image/text output
  modalities. Do not redirect it to an image endpoint based only on capability metadata.
- Read native generated images from message images in non-streaming completions and delta images in SSE. Accept only
  bounded `data:image/...;base64,...` values, validate the decoded image, and derive its actual MIME type. Do not download
  remote URLs returned in chat image fields.
- Dedicated `.imageGeneration` models use `POST /images/generations`; the existing dedicated edit flow uses multipart
  `POST /images/edits`. Dedicated responses may contain bounded base64 data or an HTTP(S) URL handled by the existing image
  repository.
- The agent's `edit_image` tool reuses that multipart edit flow with one explicitly resolved conversation image and the
  selected dedicated, vision-capable image specialist. Its authorization scope and eligibility are checked again after
  attachment preparation, immediately before upload. It never falls back to text-only generation or a chat transport.
- Dedicated generation requests include `response_format: "b64_json"` only for explicit `dall-e-2` and `dall-e-3` IDs;
  omit it for GPT image models and unknown or aliased IDs, which may return base64 data or an HTTP(S) URL.
- Chat image generation accepts text only, returns the first native image, supplies no tools, and has no fallback to a
  dedicated endpoint. Dedicated generation and editing must not be described as the same capability.
- Generated output is capped at 25 MiB. Preserve typed image data out of model-facing tool text and persist it according to
  `agent-tool-calling.instructions.md`.

## LiteLLM-Specific Endpoints

- `POST /v1/search/{search_tool_name}` executes web search and `GET /v1/search/tools` discovers configured search tools.
  Search behavior belongs to `web-browsing.instructions.md`.
- `GET /v1/mcp/server` discovers MCP servers, `GET /mcp-rest/tools/list?server_id=...` discovers their tools, and
  `POST /mcp-rest/tools/call` executes a tool with server ID, original tool name, and parsed object arguments.
- Skills use the Anthropic-compatible endpoints with `custom_llm_provider=litellm_proxy` and `?beta=true`:
  `GET /v1/skills` lists skills (cursor pagination via `after_id`/`before_id`, with `first_id`/`last_id`/`has_more`
  on the response), `POST /v1/skills` uploads a skill as multipart form-data (`display_title` plus a `files[]` .zip
  whose single top-level folder contains SKILL.md), and `DELETE /v1/skills/{skill_id}` removes one. The LiteLLM-hosted
  registry requires a database-backed server.
- The Skill Hub catalog layers on the same database-backed store: `GET /skill-hub/skills` lists hub skills with
  `query`, `tag`, `security_scan_passed`, `sort_by` (`name`, `created_at`, `updated_at`, `download_count`,
  `created_by`, `published_by`, `approved_by`, `security_scan_passed`), `sort_order` (`asc`/`desc`), `offset`, and
  `limit` (max 100) parameters, returning `skills`, `count`, `next_offset`, and the full `tags` universe.
  `GET /skill-hub/skills/{name}` reads one skill, and `GET /skill-hub/skills/{name}/content` returns its SKILL.md as
  text/markdown. Settings > Skills offers a Hub browser with search, tag filter, sort, and offset-based
  load-more pagination; tapping a skill shows its metadata, keywords, download count, and rendered SKILL.md. Hub
  browsing and installing never change the enabled-skill selection used by chat completions.
- Only the Skill Hub list response carries `download_count`; keep the list value when the single-skill response replaces
  an entry. The content endpoint answers 404 for skills without a stored archive, which is an empty state rather than an
  error, and its YAML front matter is not displayed. Load more repeats the query that produced the visible list, not
  unsubmitted search text or a filter whose request failed. Changing the server configuration clears the Hub catalog.
  Publishers control `homepage`, so only HTTP and HTTPS values become links.
- A Hub entry holds exactly one skill, and Hub entries are not `/v1/skills` rows: chat completions accept only
  `/v1/skills` IDs, and LiteLLM has no route that copies one into the other. Install therefore downloads
  `GET /skill-hub/skills/{name}/archive` (a .zip with SKILL.md at its root; LiteLLM counts every request as a download)
  and uploads it with `POST /v1/skills`, using the Hub name as `display_title`. A `/v1/skills` entry whose
  `display_title` equals a Hub name is shown as installed. A server change cancels running installs.
- The `/v1/skills` store drops the first path component of every nested file, so `SkillArchive` wraps the Hub archive in
  one folder named after the skill before the upload, copying entries without inflating them. An archive already inside
  one folder passes unchanged. Reject an archive with no SKILL.md at its root or in its single top-level folder, an
  encrypted, split, or ZIP64 archive, an entry path that leaves the archive, and anything above LiteLLM's limits of
  50 MiB and 1,000 entries.
- LiteLLM sets `download_url` only on entries with stored files. An entry without it points at a repository or plugin:
  show its `source` and an explanation instead of the Install action. `POST /skill-hub/skills/import` takes one skill per
  call and answers 422 for a repository with several SKILL.md files unless `path` or `skill` selects one; the app does
  not call it, and publishing every skill of a repository is the server operator's job.
- Enabled LiteLLM server-side sandbox skill IDs (prefix `litellm_skill_`) ride on `POST /chat/completions` as
  `container: {"skills": [{"skill_id": "..."}]}`. LiteLLM converts each entry into a tool, injects its SKILL.md into
  the system prompt, and executes sandboxed code server-side, so the client registers no sandbox skill tools of its own.
  The sandbox loop and its file collection only run on complete responses, so only a container with LiteLLM server-side
  sandbox entries requests `stream: false` and re-emits the result as chunks. Prompt-only Markdown skills keep the
  normal streaming path. When the request offers `read_skill`, prompt-only skills stay out of the container: the client
  appends a compact `## Skills` section to the system message with one line per skill (display name, description, and the
  `read_skill(name:)` hint) and no SKILL.md body. A request without `read_skill` (a model without tools, the tool turned
  off, or the loop's final answer round) keeps every enabled skill in the container, because the model could not read
  one otherwise. Names and descriptions come from `GET /v1/skills` (cursor pagination, bounded pages), cached per
  enabled set for the life of the repository, which is one turn, so completion rounds add no catalog request; an id
  missing from the catalog falls back to its id, and an unreachable catalog is cached as empty for that turn. Files the
  sandbox produces arrive as top-level
  `_litellm_generated_files: [{name, mime_type, content_base64}]`; attach them to
  the assistant message like generated images, resolving the real content type from magic bytes before falling back to
  the declared MIME type and the file extension. Enforce the shared size limit and skip oversized files with a warning.
- Enabled skill IDs persist under the MCP authorization scope they were saved with. A server switch or credential
  rotation invalidates them, so the next successful skills discovery starts from an empty selection; prune against the
  discovered IDs and re-persist the normalized set.
- Skill-enabled completions keep skills on user sends, agent rounds, and image generation. Context compaction and the
  delegated image-analysis repository run without the skill container.
- Memory Cloud mirrors the local `MemoryManager` into the LiteLLM server-side memory store under a required
  namespace. `GET /v1/memory` lists entries (query `key_prefix`, `page`, `page_size`), `GET /v1/memory/{key}` reads
  one, `POST /v1/memory` creates, `PUT /v1/memory/{key}` upserts, and `DELETE /v1/memory/{key}` removes one. Keys are
  `openclient:{namespace}:{itemId}` using the local `MemoryItem.id` UUID.
- Sync never runs without a namespace: the toggle needs one, and a stored "on" without one is turned off. Settings
  prefills an empty namespace from `GET /v2/user/info` (`user_alias`, then `user_email`, then `user_id`) and leaves it
  empty when the key may not call that route. Colons, slashes and spaces in a name become hyphens, because the name is
  part of a key and a URL path. The field is locked while sync is on.
- Memory Cloud syncs when the app reaches the home screen, then every five minutes until it goes to the background.
  All windows share `MemoryCloudSyncScheduler`, and returning to the app within a minute does not sync again. The
  schedule runs only the LiteLLM lane. It posts `memoryDidChangeExternallyNotification` only when something changed.
- Saving another server turns sync off and clears the namespace, so memories never reach a server the user did not
  choose them for. Changing only the key keeps both. A sync that is running stops when the server, the key or the
  namespace changes.
- Each mirrored entry carries a `metadata` sidecar `{"schema": 1, "enabled": …, "source": "user"|"model",
  "createdAt": …, "updatedAt": …}` because LiteLLM keeps `value` as opaque text and has no enable flag or source
  concept; context injection filters on `enabled`. Listing paginates at `page_size=500`.
- The local `MemoryManager` stays the source of truth on the device. On enable, pull the full prefix namespace, merge
  by item id and `updatedAt` (newer wins for content; local-only items are pushed), then keep pushing deltas:
  add → `POST` (fall back to `PUT` on `409`), update → `PUT`, delete → `DELETE` treating `404` as already deleted so
  deletes stay idempotent. Every delete also upserts a tombstone entry `openclient:{namespace}:deleted:{itemId}`
  whose value is the delete time; reconciliation merges tombstones into the local deletion markers and keeps them in
  the namespace, so devices that sync later converge the same delete instead of resurrecting the item. `deleteAll`
  writes one tombstone per removed item. Pushes send the stored revision and the local deletion marker's time, never
  the caller's copy or the wall clock, because other devices order by those values. A failed push keeps the local
  mutation and marks the memory; `reconcileMemoryCloud()` publishes the missing items and local deletion markers, writes
  nothing for converged rows, and surfaces the error. Turning sync off stops pushing and leaves remote entries in
  place. Two namespaces keep separate pools; two LiteLLM keys sharing a `user_id` observe the shared-pool behavior end to end.
- A memory whose row has another `user_id` belongs to a teammate. It is read-only on the device: edits, deletes and
  the enable switch are unavailable, `MemoryManager` rejects them, `deleteAll` keeps it, and the server copy always
  wins. The current user comes from `/v2/user/info`, or from the `user_id` of the first row this key creates. While it
  is unknown, a `403` on a write marks the memory as someone else's, but only if the memory API still answers the key.
  A tombstone counts only when the memory's owner wrote it, because LiteLLM lets any member create one. When a
  teammate's row leaves the server, its local copy moves to recovery and is never published as the user's own.
- `403`, `409`, `413` and `422` on a write concern one memory: record the status, show it on that memory in Settings
  and continue with the others. Every other failure stops the sync and marks the unsent memories as pending. Statuses
  and the resolved user live in `MemoryCloudState.json`, which stays on the device and out of iCloud and backups.
- LiteLLM returns `400` when the key has no `user_id`/`team_id` and `403` when the key can read a row but not change it,
  such as a teammate's; synchronization maps each to its own actionable message. `metadata` is arbitrary JSON and an
  unfiltered list returns other clients' rows, so an unrecognized sidecar decodes as absent. The availability probe is
  `GET /v1/memory`: a `404` marks the feature unavailable the same way missing
  search or MCP endpoints disable only those optional features. The toggle and namespace live in the Keychain server
  record and are offered only when the configured server is detected as LiteLLM.
- `/v1/memory` is in none of LiteLLM's built-in route groups. Reads return `403` for a key limited to
  `llm_api_routes` and `401` for an unrestricted key of a non-admin user; both need `/v1/memory` in the key's
  `allowed_routes`, so both map to one error and an info notice that names the route. When the probe fails while the
  user is enabling the toggle, turn it back off and keep the error visible. A failed probe on load leaves the
  setting on.
- After successful tool discovery, absent or empty server `allowed_tools` metadata adds no client-side restriction:
  LiteLLM can redact it to `[]` for route-restricted virtual keys, while the tools endpoint enforces server permissions.
  Nonempty lists still filter discovered tools. An empty successful tool response removes previous tools. For failed-server
  retention, preserve the conservative policy: an explicit empty list does not retain previous tools or enabled IDs.
- Missing search, MCP, or Skills endpoints disable only those optional features. They must not prevent model listing
  or chat.
- Connection testing uses `GET /models`. LiteLLM detection separately uses `GET /health/readiness`, which must
  return a successful JSON object. `litellm_version` in that object identifies LiteLLM. Newer LiteLLM versions omit it
  from the public response, so when it is missing, `GET /health/liveliness` must return the JSON string `"I'm alive!"`.
  Both probes send custom server headers but never the API key.
- Audio transcription uses `POST /v1/audio/transcriptions`; speech synthesis uses `POST /v1/audio/speech`.
- Without a speech server, chat finds speech models in the catalog by LiteLLM `mode`: `ResolveAudioModelIdsUseCase` returns the
  saved or first `audio_speech` model for Read Aloud and the saved `audio_transcription` model for dictation, falling back to
  Apple speech recognition.
- Read Aloud uses the selected `audio_speech` model and its stored voice (default `alloy`). Trim surrounding whitespace
  from custom voice IDs and retain the previous voice on empty input. Resetting app data clears all per-model voices.

## Speech Server

- Settings > Server configures a speech server separately from the chat server: server URL, optional API key,
  speech-to-text model, text-to-speech model and voice. It lets speech run on a server such as Speaches, vLLM or Ollama without LiteLLM.
  The server URL may end in `/v1`; the base-URL rule above applies.
- `SettingsManager` stores the URL, both models and the voice in `UserDefaults` and the optional key in `KeychainManager`
  under its own account (`speechServerAPIKey`). Absent values mean not configured. `deleteAll` removes all of them. They are
  installation-wide: not in conversation backups, iCloud data or server headers, and speech requests carry no custom headers
  or automatic chat-ID header.
- A direction uses the speech server only when the server URL and that direction's model are nonempty after trimming:
  `SpeechServerConfiguration.usesServerTranscription` and `usesServerSpeech`. Otherwise the direction keeps the chat-server
  behavior above, so a speech server configured for text to speech alone leaves dictation unchanged.
- `AudioTranscriptionRepository` and `TextToSpeechRepository` read the configuration per request. When a direction uses the
  speech server, they build an `APIClient(session:serverBaseURL:apiKey:)` for it and send the configured model, and the
  configured voice for speech, ignoring the model and voice passed by the caller. Otherwise they use their injected chat
  client, the passed model and voice.
- `ResolveAudioModelIdsUseCase` returns the speech server's model IDs for the directions that use it, so chat offers the
  record and read-aloud actions without a catalog speech model. On-device chats that ask before sending audio name the speech
  server as the destination in that case.
- Validate the server URL at the editing and persistence boundary: empty or an http(s) URL with a host, like the main server
  URL; `setSpeechServerConfiguration` stores nothing and returns false otherwise, and Settings shows a localized error
  without echoing the entered value. Never log the key or request bodies.
- Synthesize short replies in one request. For longer, completed replies, group whole sentences and split only after
  sentence-ending periods (including their CJK equivalents). Keep long sentences intact and include any unpunctuated
  tail. Reuse the reading's captured chat client, model and voice for every request. Start at most one request ahead,
  only once the current clip is playing; never replay completed clips on error.

## Security And Logging

- Validate HTTP status before decoding. Map authentication, rate limiting, transport, timeout, and malformed responses to
  the existing typed errors without exposing server payloads. Preserve current cancellation behavior unless the task
  explicitly changes it together with its callers.
- Preserve the limits already enforced for generated images, MCP values, tool results, and delegated image inputs. New or
  changed upload and download paths should reject oversized content as early as their transport API permits. Accept remote
  image downloads only on the dedicated image response path and only over HTTP(S).
- Log request method, relative endpoint, status, counts, sizes, timing-relevant state, and redacted errors only in debug
  builds. Never log request or response payloads, SSE chunk previews, prompts, messages, tool arguments/results, OCR,
  base64/data URLs, downloaded content, API keys, or authorization scopes.
