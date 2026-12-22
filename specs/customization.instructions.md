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
  selected, customization is off: no metadata runs and the static starters remain.
- Settings has a Customization page under Models, beside Chat, Images and Speech, with the model picker and its
  current choice shown on the Models row. It reuses the existing Models page presentation.
- Every customization call is one non-streaming chat completion sent to the server that serves the selected model,
  through the app's ordinary chat-completion boundary with no tools, no streaming and no conversation transcript. It
  creates no conversation or message, is not shown in history, is not added to memory and posts no notification.
- Inputs are bounded: transcript excerpts, agent card context, tag names and project names fit a small fixed character
  budget. The output is one small fixed-size JSON object, and the call has a short timeout (20 seconds) and a low
  output-token cap.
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
- The metadata run happens automatically once per conversation, after the first assistant reply finishes. It fills
  only fields the user has not set:
  - the title placeholder derived from the first message is eligible (a model chat's first 50 characters; an agent
    chat's session name or first 50 characters), while a title the user chose is not;
  - an empty tag list is eligible; existing tags are kept and never replaced or removed;
  - an unplaced conversation is eligible; a conversation already in a project keeps its project.
- The user's own edits always win. An explicit rename, tag edit or project move from any surface marks that field as
  user-owned, and neither the automatic run nor a manual regenerate touches it afterwards. User ownership is recorded
  per field in a local customization ledger keyed by conversation id, stored beside the agent bindings and outside the
  `Conversation` Codable format and the backup and sync contracts, so older builds and other devices are unaffected.
- The manual action — "Update Metadata" in the chat menu and the history context menu — runs the same generation for
  the fields that are not user-owned, and leaves the current values in place on failure.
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
- One generation returns at least four candidate starters; the app shuffles them and shows four. Each starter is a
  single-line prompt of at most 60 characters with an icon chosen from a fixed SF Symbol allow-list named in the
  prompt; an unknown or missing icon falls back to a default symbol. A generation runs when the grid appears or is
  refreshed, and a target change discards the grid and generates for the new target. The last generated set is reused
  for an empty chat while a call is pending or when it fails.
- Tapping a tile sends its text exactly as typing and sending would: an agent chat creates its session on that first
  send, and a model chat sends with the current model. A tap never sends to a target other than the one the grid was
  generated for.
- With no customization model selected, or before the first generated set arrives, the grid keeps the static
  `ConversationStartersManager` starters. `GetConversationStartersUseCase` remains the seam through which a chat view
  model obtains starters.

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
  skipped; agent card context for starters; fallback to the static starters on failure, timeout and no model; target
  switch; cancellation; and the ledger's persistence.
- A scripted chat-completion double stands in for the server; no test contacts a real server or agent.
