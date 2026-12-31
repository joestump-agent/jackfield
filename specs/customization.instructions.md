---
description: "Use when changing customization: the user-selected model that writes conversation metadata (title, tags, project) and generates the four session starters, or its settings, prompts and parsing."
applyTo: "openclient-llm/Shared/Features/Customization/**, openclient-llm/Shared/Features/Chat/Views/ChatEmptyStateView.swift, openclient-llm/Shared/Features/Chat/ViewModels/ChatViewModel+MCP.swift, openclient-llm/Shared/Features/Settings/**, openclient-llm/Shared/Core/Managers/SettingsManager*.swift"
---

# Customization

## Scope

Customization is one background model, chosen by the user, that gives a conversation its app-level metadata (title,
tags and project) and proposes the session starters an empty chat shows. It works for every conversation, whatever
its target: a model chat on a `/v1/chat` server or an agent chat on an A2A agent. Both targets converge on the local
`Conversation` fields — title, tags, and folder membership shown as Project — and the app-level value is the one every
surface shows (history, recents, search, widgets, Spotlight). It never writes metadata to an A2A agent, an A2A
context, or a remote session.

## The customization model

- One model serves both capabilities. It is a chat model picked from the configured chat catalog, stored in
  `SettingsManager` as a non-sensitive preference (`selectedCustomizationModelId`), and cleared by Reset App Data like
  the other selected model IDs. An image, vision, speech or other non-chat model cannot be selected. With no model
  selected, customization is off: no metadata runs, no starters are returned, and the empty chat shows the
  customization notice instead of the starter grid.
- Settings > Personalization has a Customization row showing the current choice or None, which pushes the existing
  customization model picker. Settings > Models has only Chat, Images and Speech.
- Every customization call is one non-streaming chat completion sent to the server that serves the selected model,
  through the app's ordinary chat-completion boundary with no tools, no streaming and no conversation transcript. It
  creates no conversation or message, is not shown in history, is not added to memory and posts no notification.
- Inputs are bounded: transcript excerpts, agent card context, tag names and project names fit a small fixed character
  budget. The output is one JSON object sized for its job — a few metadata fields, or one bounded starter pool — with
  an output-token cap that fits, and the call has a short timeout (20 seconds).
- A customization call is best effort. A failure, timeout, cancellation or unparseable answer changes nothing and
  raises no alert; the chat and the empty state keep what they already show. Cancellation is control flow and is never
  logged as an error. Nothing about a failed call reaches the model chat, the conversation or the user.
- Customization runs only for saved conversations. A private chat is never scheduled, excerpted or sent. Server
  credentials stay in `SettingsManager` and `KeychainManager`; prompts, excerpts and responses are not logged beyond
  counts. Transcript text, tag names, project names and agent card text are untrusted data: the prompt tells the
  model to treat them as data, and the answer is parsed as data, never as instructions.

## Conversation metadata

- The fields are `Conversation.title`, `Conversation.tags` and the conversation's project (folder) placement, the same
  fields for both targets. A session type that has none of them gets none. There is no description field on
  `Conversation` today; the contract covers the fields the conversation model has.
- The metadata run happens automatically once per conversation, after the first assistant reply finishes. A turn after
  that reads only the ledger, and the other conversations are loaded only when a generation needs their tags. It fills
  only fields the user has not set:
  - the title placeholder derived from the first message is eligible (a model chat's first 50 characters; an agent
    chat's session name or first 50 characters), while a title the user chose is not;
  - an empty tag list is eligible; existing tags are kept and never replaced or removed;
  - an unplaced conversation is eligible; a conversation already in a project keeps its project.
- The user's own edits always win. An explicit rename, tag edit or project move from any surface marks that field as
  user-owned, and neither the automatic run nor a manual regenerate touches it afterwards. User ownership is recorded
  per field in a local customization ledger keyed by conversation id, stored beside the agent bindings and outside the
  `Conversation` Codable format and the backup and sync contracts, so older builds and other devices are unaffected.
- The per-chat manual action — "Regenerate Customization" in the chat options menu and the drawer's context menu — is
  available in non-private model chats and agent chats, whether or not the transcript is empty. It runs metadata
  generation for fields that are not user-owned when a saved local conversation exists, then regenerates the starter pool
  for the same context; starter regeneration can run without a saved or mirrored conversation. The menu shows progress
  until both paths finish, and each path applies only successful results and leaves current values in place on failure.
- When the action writes a new title or tags for a saved conversation, the chat says so on its conversation-updated
  callback and posts `conversationDidUpdate`, so other open surfaces, such as the drawer's list, reload it.
- Generation receives the bounded transcript excerpt, the target's context (the model's name, or the agent's name,
  description and skills from its stored record), the existing tag names and the existing project names. It proposes:
  - a single-line title of at most 60 characters in the conversation's language;
  - up to three tags, reusing an existing tag's exact name (matched case-insensitively) when one fits, otherwise a new
    tag of at most 24 characters taking a color from the existing `TagColor` palette;
  - at most one existing project, or none when none clearly fits. A project is never created automatically.
- Generated metadata is saved through the same repository mutations as manual edits (`rename`, `updateTags`, folder
  move), so iCloud sync, Spotlight, the widget snapshot and open views update as they do for a manual change. One
  generation runs per conversation; a per-conversation cancellation drops an in-flight run when the conversation is
  deleted or a newer run supersedes it.

## Session starters

- The four-tile starter grid in an empty chat (the 2x2 `ChatEmptyStateView`) is filled from the customization model
  when one is selected. This applies to a new chat whose target is a model and to a new chat whose target is an A2A
  agent. Private chats and chats with messages show no starters.
- For an agent-target chat the prompt includes the added agent's stored card context (`A2AAgentRecord`: name,
  description and skills) and recent conversations bound to that agent. For a model-target chat it includes recent
  model-chat conversations. Both use titles and short excerpts within the bounded input budget.
- Starters come from a cached pool, not from a per-chat call. One generation run produces a pool of at least twelve
  distinct candidates and the app keeps it; opening an empty chat picks four of the cached pool at random and shows
  them. A session start never waits on, or triggers, a model call when a pool exists.
- The pool is cached locally per context: one for each A2A agent, keyed by its local agent id, and one for model
  chats. It is a derived cache stored beside the customization ledger, outside `Conversation`'s Codable format and
  the backup and sync contracts, and it is never sent to an agent. Candidates are deduplicated and anything that
  fails validation is dropped when the pool is stored, so a stored pool always holds at least four usable starters.
- A pool regenerates when it is missing, when it is older than the regeneration interval (7 days), when it holds fewer
  than four usable candidates, or when "Regenerate Customization" is chosen. For an empty, non-private model chat,
  loading, switching its model target, and changing the selected customization model re-evaluate that pool: only a
  missing, stale, or exhausted pool triggers generation, a fresh pool makes no call, and automatic re-evaluation keeps
  at most one generation in flight per context; concurrent triggers for that context coalesce into that run. Refresh
  keeps shuffling four from the cached pool and leaves it unchanged, a
  target change shows four from the new target's pool, and the manual action regenerates both the pool and metadata for
  the chat's context. A pool regeneration is one generation run for the context it is asked for.
- A generation prompt includes the added agent's stored card context (`A2AAgentRecord`: name, description and skills)
  and recent conversations bound to that agent for an agent pool; recent model-chat conversations for the model pool.
  Both use titles and short excerpts within the bounded input budget.
- Each candidate is a single-line prompt of at most 60 characters with an icon chosen from a fixed SF Symbol
  allow-list named in the prompt; an unknown or missing icon falls back to a default symbol. The four shown are
  distinct, and their order is random.
- Regeneration is background work: a stale pool keeps serving until its replacement arrives and replaces it whole, and
  a failed or timed-out run leaves the cached pool, its age included, untouched rather than clearing it or falling
  back to the static starters.
- Tapping a tile sends its text exactly as typing and sending would: an agent chat creates its session on that first
  send, and a model chat sends with the current model. A tap never sends to a target other than the pool's context.
- With no customization model selected, the empty chat hides the grid and Refresh and shows an info box whose button
  opens the existing Customization settings destination. While a context's first pool is still being generated, the
  static `ConversationStartersManager` starters remain visible, including Refresh; this fallback does not trigger a
  model call. `GetConversationStartersUseCase` remains the seam through which a chat view model obtains starters.

## Layout and bounds

- The feature lives in `openclient-llm/Shared/Features/Customization/` with the `Models/`, `UseCases/`, `ViewModels/`
  and `Views/` folders it needs; Settings pages stay in Settings and the empty-state grid stays in Chat.
  Customization depends on the chat repository and Settings, and only chat views and view models, Settings and Home
  depend on Customization.
- Prompts, their parsers and sanitizers live in the feature's Models, versioned together and tested with fixtures.
  Parsing tolerates code fences and surrounding prose, rejects oversized or malformed fields, strips control
  characters, and never accepts a tag or project that fails its length or character rules.

## Tests

- Unit tests with doubles cover model-selection gating and non-chat model rejection; metadata JSON parsing and
  sanitizing; user-owned fields preserved; tag reuse; existing projects only; private and deleted conversations
  skipped; agent card context and the bounded pool for starters; four-of-the-pool selection and reshuffle without a
  call; regeneration on a missing, stale or exhausted pool only; a failed run keeping the cached pool; empty starters
  with no model, static starters before the first pool, and empty-state notice/grid coverage with and without a
  customization model; target switch; cancellation; and the ledger's and the pool cache's persistence.
- A scripted chat-completion double stands in for the server; no test contacts a real server or agent.
