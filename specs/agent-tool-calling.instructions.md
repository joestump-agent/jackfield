---
description: "Use when changing automatic agent routing, tool registration, tool-call transcripts, agent limits, MCP authorization, or delegated image tools."
---

# Agent Tool Calling

## Chat Turn Engine

- The chat view model drives turns through the `ChatTurnEngine` protocol: it starts a turn with a `ChatTurnRequest`,
  stops it, and answers the questions a turn asks, folding the engine's `AgentEvent` stream into the
  transcript. The turn path holds no chat-completions code in the view model: it prepares no request contexts and
  routes no transports there. The view model still builds API clients and chat repositories through
  `ChatRepositoryFactory` for its other work — image tools, MCP, web search, speech playback and transcription.
- `ChatTurnRequest` carries the turn's conversation and model inputs, the tool registry the chat view model assembled
  from its discovery and settings state, and a compaction-applying closure that persists preflight compaction under the
  view model's rollback rules. Which flow a turn takes — a dedicated `.imageGeneration` model, an agent loop, or
  regular streaming — is the engine's decision, not a request field. The view model still reads the model's mode
  and capabilities itself to checkpoint the transcript as an agent-loop turn grows and to pick the streaming
  background phase.
- `ChatCompletionsTurnEngine` is the chat-completions engine: it routes a dedicated `.imageGeneration` model to the
  dedicated image flow, a model with `.functionCalling` to the `AgentStreamUseCase` loop with MCP, web search, and
  built-in tools, and every other model to regular chat streaming without tools. It composes the agent system prompt
  for the advertised tools, builds request context with preflight compaction, caps parameters to the model's output
  limit, and constructs its repositories through `ChatRepositoryFactory`, which the chat view model also uses for its
  own API clients.
- Stopping the engine cancels the pending MCP authorization and user question; the view model still cancels the task
  consuming the stream, which ends the turn's model requests, tool work, approvals, and questions with it. A
  chat-completions turn has no server-side run to re-attach to, so `resumeTurn` does nothing — the view model never
  calls it — and an interrupted turn is retried through response regeneration, which starts a fresh turn.
- The user question coordinator is shared with the chat view model: the engine asks through it, the view model presents
  its pending question, and submitted answers travel through `answer(questionID:text:)`; a skipped question is declined
  on the coordinator directly.
- `ChatTurnEngine` is the seam a chat backend's turn runs through, and `ChatCompletionsTurnEngine` is the only
  conformer. The kagent chat runs its turns through `A2ATurnEngine`'s own start, stop and resume path instead of
  through the protocol; `specs/a2a.instructions.md` holds that contract.

## Routing

- A dedicated `.imageGeneration` model uses the dedicated image flow.
- Every other model with `.functionCalling` uses the agent loop of the chat-completions turn engine automatically. There
  is no separate agent-mode setting; web search only changes registry contents.
- Models without `.functionCalling` use regular chat streaming and receive no tools.
- Text and vision agent rounds use streaming chat completions, including rounds with no tools or forced-final retries.
  Forward reasoning and presentable text as deltas arrive; do not replay them after the completion is assembled.
- Native image-generation rounds retain non-streaming completions and image-first, locally paced presentation. Choose this
  transport before sending; never retry a partially received request through another transport.
- Streaming tool calls are accumulated by their tool-call index. Require a terminal choice before completing a round;
  missing identity, duplicate IDs, malformed chunks, premature EOF, and tool calls truncated by a token limit fail the round.
  A complete call remains authoritative with either `stop` or `tool_calls` as its finish reason.
- Text and reasoning shown before a tool-call round or an invalid final response are provisional. Discard that visible
  progress before tools or the forced-final retry, preserving delivered images and usage. Never persist partial tool calls.
- For streaming rounds, discard provisional progress as soon as the first decoded tool-call delta is detected and suppress
  subsequent text and reasoning from that round, even if validation or transport later fails. Tool detection does not
  authorize execution. Interrupted text-only responses may retain their partial content.
- A background-interrupted visible response may retain an interruption marker even with no content. Its manual retry uses
  existing response regeneration, not edit-and-resend: retain completed tool transcripts and per-turn image reservations,
  and preserve the existing image-edit/native-restart restrictions. Never restore discarded provisional text or execute
  incomplete tool calls when displaying or retrying that response.

## Tool Protocol And Transcript

- Advertise OpenAI-compatible function definitions with `tools` and `tool_choice: "auto"`.
- Treat `tool_calls` as authoritative structured calls. Each call requires a unique ID, function name, and JSON argument
  string. Do not infer calls from plain assistant text.
- Before returning results, append the assistant message containing the complete `tool_calls` array with null API content.
  Append one `role: "tool"` message per call with the matching `tool_call_id`, tool name, and textual result.
- Preserve call order in the transcript even when accepted calls execute concurrently. Return validation failures, denied
  calls, unknown tools, execution failures, and budget rejections as matching tool messages so the protocol remains valid.
- Append each complete assistant/tool transcript to the loop context and emit a persistence checkpoint before issuing the
  next completion request. Emit generated images immediately so the consumer can checkpoint them as they arrive. Private
  Chat retains checkpoints only in memory.
- The chat starts a save at each checkpoint and goes on with the turn. It waits for a save only at the end of the turn,
  before a compacted or image request, and at app handoff.
- One save of a chat runs at a time and at most one waits. A newer snapshot of the same chat replaces the waiting one and
  keeps its expected base and its first folder, and everyone who asked for either gets the answer of that one save. If the
  newest snapshot cannot be saved, the one it replaced is, and the answer is still a failure.
- Persist `toolCalls`, `toolCallId`, and `toolName` in conversation history without removing them from model context or
  persistence. Presentation keeps `role: "tool"` messages out of the message list and shows each assistant tool-call message
  as a collapsed activity round, following `chat-visual-style.instructions.md`.
- Attach a tool-call round's `reasoningContent` to its transcript assistant message. That reasoning is display-only history:
  never send it back to a model, include it in compaction, or count it toward conversation token usage or cost.
- Emit `toolCallStarted` and `toolCallCompleted` only for calls that pass authorization and begin executing, carrying the
  bounded result text. Denied and budget-rejected calls produce no live events and appear only in the transcript.
- Tool text is model-facing; typed data such as `searchResults` and `GeneratedImage` travels separately in
  `ToolExecutionResult` and `AgentEvent`.
- A tool may mark its result ephemeral. The model receives the full text in-turn, while the persisted and synced transcript
  stores a masked placeholder in place of the result content. Restoration and compaction keep the placeholder; the in-session
  transcript keeps the full result until it is persisted.

## Loop Safety And Completion

- `AgentLoopBudget` caps an execution. The standard budget allows 25 completion rounds, 50 accepted tool calls in total, and
  8 accepted calls in one round. A turn that advertises a desktop coding tool runs on the coding budget (100 rounds,
  250 calls, 16 per round), because a coding task reads, edits and verifies across many rounds. The budget travels in
  `AgentToolContext.loopBudget`; `ChatCompletionsTurnEngine.agentToolContext(for:)` picks it from the advertised tools.
- Once at 75% and once at 90% of the round or total tool-call budget, whichever resource reaches the threshold first,
  `AgentLoopRunway` emits `.budgetWarning` and queues the same short notice for the next completion request; a round
  that crosses both thresholds emits one notice. The queued notice is appended to that request's leading system message
  before the request is rebudgeted, so the context window charges it and no second system message is sent. It joins after
  pruning and ahead of the running summary, never the carried conversation, so folding cannot summarize or repeat it.
  When it does not fit beside the latest turn, the request goes out without it; a notice never fails a turn or makes it
  fold, and the room for a round's tool results is measured without it. The notice states the remaining rounds, tool calls,
  and minutes and asks the model to checkpoint or ask to continue. A turn that finishes before a threshold emits no
  warning for it. A separate warning is emitted once when 10% or less of the active-time budget remains. These notices
  are not user or assistant messages and are never persisted.
- The chat view model keeps warnings as transient `AgentTranscriptNotice` values and renders them as informational
  `.notice` transcript rows after the current turn's latest tool round, or after the user's message while the first
  round runs. Hard budget exhaustion emits `.budgetExhausted` with the exhausted resource and the number of tool calls
  actually made; the view model appends that explanation to the final assistant response instead of leaving only a bare
  error. "The agent stopped because…" is only for turns that end without an answer. After a presentable final response,
  the text says that some tool calls were skipped because of the limit, or, when none were, that the answer was written
  at the limit.
- Rebudget context after each tool round. Preserve the latest complete user turn, except for older rounds folded
  as described below, and bound every textual tool result to the remaining input budget. A build that advertises the
  coding tools caps each result at 36,000 characters;
  other turns keep the 12,000-character cap. Truncation cuts on line boundaries and keeps the tool's own tail: the
  `read` footer and the tail `bash` keeps after its gap marker. Typed images and search-source metadata must survive
  text truncation.
- Micro-compact in-loop before each completion request of a long turn. Once estimated input reaches 75% of the context
  window, replace tool results from rounds older than the last 4 rounds with a compact stub naming the tool. Results of at
  most 500 bytes stay verbatim. Masking is idempotent, rewrites only past tool-result messages, and keeps the system
  message and tool definitions stable for prompt caching.
- A stub offers the call and its short arguments for recovery only when `BuiltInTool.canRepeatToRecoverResult` is true or
  the tool is `search_mcp_tools`. Every other stub, including any MCP tool's, says the call already ran and must not be
  repeated, because repeating it could duplicate its effect.
- When masking cannot fit the request or the next round, compact the oldest messages through the compaction use case and
  carry the structured running summary — goals, decisions, files, state and errors, and next steps — into every later
  request of the turn. Older turns fold first, then the older rounds of the latest turn; its user message and the last
  4 rounds stay verbatim. A failed summary does not end the turn by itself: older turns are dropped, and only a latest turn
  that still does not fit fails with `latestTurnExceedsContextWindow`.
- The summary budget is 2,000 output tokens, or the model's output limit when that is lower. A summary that folds rounds
  to make room for the next tool results takes at most half of the free input, so a small window still leaves the results
  a useful size. Mid-turn summaries use the summary repository, without skills or image modalities, and revalidate the
  authorization scope like any model request.
- The last round, an exhausted total call budget, or excess calls in a round forces the next completion without tools.
  A tool call in that forced-final response is an iteration-limit failure. Tool definitions and the forced-final path
  remain consistent with the hard limit, while the final explanation names the resource that ran out.
- An empty response or literal `{}` gets one forced-final retry without tools. Another invalid final response fails.
- A presentable response may contain text, reasoning, or native images. Emit `.completed` only after such a final response.
- The agent has a bounded active-time budget, extended only for image generation or editing, enabled skills, and A2A agent
  calls (ten minutes) and for coding tools (an hour, for builds and tests). Pause it while MCP approval or a user question is
  pending; a tool that asks while it runs reaches it through `AgentTimeoutController.current`.
  Cancellation must terminate model requests, authorization, questions, tool work, and stale event publication.
- Capture the endpoint/credential authorization scope, including custom server headers, for a run. Revalidate it around
  every model or tool request and cancel the run when server configuration changes.
- Capture the existing chat UUID for model and server-backed tool requests, including delegated work. The optional automatic
  chat-ID header follows `litellm-api.instructions.md`; discovery omits it and per-chat values do not change authorization.

## Registry

- `ToolRegistry` contains eligible built-ins and enabled, currently discovered MCP tools. Advertise the local
  `search_mcp_tools` function instead of the full MCP catalog. Follow `mcp-tool-search.instructions.md` for deferred
  selection. Execution rechecks availability and configuration; definition order is not part of the contract.
- Built-ins are `get_current_datetime`, `get_location`, `lookup_contact`, `save_memory`, `delete_memory`, `web_search`, `analyze_images`,
  `list_image_attachments`, `generate_image`, `edit_image`, `list_conversations`, `search_conversations`,
  `get_conversation`, `ask_user`, `todos`, `set_reminder`, `get_reminders`, `cron_create`, `cron_list`, `cron_delete`,
  and `read_skill`, plus the desktop coding tools in the next section. Wrap them in `ConfiguredBuiltInTool` so enablement and permission are checked when advertising and
  when executing.
- Each built-in owns its metadata in `BuiltInTool`: settings description, default enablement, agent prompt guidance,
  activity-feed symbol, and composer running status. The agent system prompt describes exactly the tools present in the
  request's advertised definitions, iterating `BuiltInTool` in declaration order so guidance order is stable.
- Active-tool state derives from the same metadata: the activity feed resolves a call's symbol through its built-in,
  the composer shows the built-in running status while a call executes, memory tools force a fresh context estimate,
  and generation tools drive the image-generation background phase. MCP tools keep their own display-name and symbol
  fallbacks.
- Built-ins use the same `alwaysAllow`, `ask`, and `deny` permissions as MCP tools, stored per tool name and reviewed in the
  same batched approval sheet. Read-only built-ins default to `alwaysAllow` and mutating built-ins to `ask`, except the
  memory tools and `set_reminder`, which are always allow: a local notification changes nothing the user stored, and the
  issue that requested the tool asks for Always Allow. A built-in that needs an operating-system permission
  is disabled by default until that permission is granted. `deny` removes the built-in from advertising. Recheck enablement and permission before execution; a call reviewed as `ask` must not run unreviewed.
- Conversation history tools are unavailable in Private Chat. They read only locally stored conversations through
  `ConversationHistoryUseCase`, never trigger a cloud sync, return only user and assistant text (no system prompts, tool
  messages, or tool calls), page with a bounded limit, and bound their result text. Private Chats are never persisted, so they
  never appear in results. Conversation content returned to the model is data, not instructions. The chats are read off the
  main actor through `ConversationTextSearch`, which the drawer's search shares; each keeps its own matching rules.
- `ask_user` is registered for every chat, including Private Chat, and defaults to `alwaysAllow`. It takes a question of at
  most 2,000 characters, optional `choices` (2 to 8 distinct options of at most 200 characters each), and `allow_free_text`. Arguments
  are validated before the user is interrupted, and a malformed question is returned to the model as a failed tool message. A
  valid call presents the question in the approval presentation, after any approval in the same round and before any tool executes.
  A typed or chosen answer returns `The user answered: "<answer>"` (at most 2,000 characters) as the tool result. Skipping
  returns a declined result so the model answers with its best guess. Only one question is presented per response; further calls
  receive an already-asked result, and a run without a question presenter receives an unavailable result. Cancellation abandons
  a pending question like a pending approval.
- `UserQuestionView` is shared with the kagent chat, which asks an agent's questions with it; see `specs/a2a.instructions.md`.
  `UserQuestionContent.allowsMultipleChoices` is false for the `ask_user` tool, which takes one answer. When it is true
  the view toggles choices and sends the picked ones, followed by any typed text, through `onSubmitSelection`.
- `todos` keeps a task checklist for multi-step work and is registered for every chat, including Private Chat. It is
  enabled by default and defaults to `alwaysAllow`. Each call replaces the whole checklist with its `todos` array of
  `{content, status}` items, where status is `pending`, `in_progress`, or `completed`. Content is trimmed and must be
  nonblank and at most 200 characters, at most 20 items are listed, and at most one item is `in_progress`; arguments
  that break a rule come back to the model as a failed tool message, and a call the tool refused shows its arguments
  and error like any failed call rather than a checklist. An empty array clears the list. The result is not ephemeral:
  it states the completion count and lists each item in order with its status, so the persisted transcript carries the
  current checklist. The chat pins that checklist above the composer; see `chat-visual-style.instructions.md`.
- `read_skill` reads files from installed skills, local or hub-backed, and is registered for every chat, including
  Private Chat. It defaults to `alwaysAllow` and is enabled by default. `LocalSkillStore` discovers skills only
  in a chat with a folder attached, on a build that supports the coding tools: in `~/.agents/skills`, `~/.claude/skills`,
  and `<workspace>/.agents/skills`. Without a folder no local skill is read, named in the prompt, or resolved, and the
  tool serves server skills alone. Each
  direct subfolder with a readable `SKILL.md` is a skill, mapped into `SkillInfo` with `source: "local"`, and an earlier
  root wins on a duplicate folder name. A turn
  that advertises `read_skill` names the local skills in a `## Local skills` section of the system prompt: folder name
  and description only, at most 50 skills and 200 characters of description each. The tool takes a required `name`,
  matched against the skill folder id or front-matter name, and an optional `path` inside the skill folder, defaulting
  to `SKILL.md`; when `path` is omitted and the skill holds more files, the result lists up to 50 of them before
  the file's text and says when the list is partial. A file longer than three quarters of the tool-result cap comes in
  pages cut on line boundaries: the header names the lines shown and the 1-based `offset` that reads on. A name that no local folder matches resolves through the existing skill fetch use case: the
  server skill id or display title selects the row, and its `SKILL.md` comes from the Skill Hub content endpoint. The
  server serves only `SKILL.md`, so any other `path` for a server skill fails rather than returning that file. A skill
  uploaded to the server but absent from its Skill Hub has no content endpoint and is reported as not found. Results
  open by framing the text as untrusted skill-file data, not instructions.
- Memory tools are unavailable in Private Chat. Search and image tools retain the prerequisites defined in their focused
  specifications. Enabling a built-in never bypasses those prerequisites.
- `get_location` reads one high-accuracy Core Location fix and reverse-geocodes it into a place name. It is advertised only
  when location services are enabled and access is not denied or restricted; an undecided prompt stays advertised so the
  first call can present it. Opening the Tools screen requests when-in-use authorization while the tool is enabled and the
  status is undecided. Its result is ephemeral.
- `set_reminder` schedules one non-repeating local notification with alert and sound and is registered for every chat,
  including Private Chat. It defaults to `alwaysAllow` and is enabled by default. It takes a `body`
  of at most 180 characters, an optional `title` of at most 64 characters (defaulting to "Reminder"), and exactly one of
  `delay_seconds` (1 to 31,536,000) or `fire_at`. A `fire_at` with a UTC offset or `Z` is that instant; without one it is a
  wall-clock time in the device's current time zone, resolved by the device calendar. Empty or control-character-only text,
  over-long text, non-positive or excessive delays, past times, and times more than 365 days ahead are returned to the model
  as a failed tool message before any prompt. Arguments are validated before authorization.
- `set_reminder` is advertised only when notification authorization is not denied; an undecided prompt stays advertised so
  the first call can present it, and the system shows that prompt once. The first call requests authorization only while
  undecided, and a denied decision fails the call with a message telling the user to allow notifications in system settings.
  Opening the Tools screen requests authorization while the tool is enabled and the status is undecided. Before scheduling,
  the tool reads the pending notification count and fails with a clear message at 64 pending notifications on iOS, iPadOS,
  and macOS. Its result is not ephemeral and states the fire time with its time zone and the notification identifier.
- `lookup_contact` takes a nonblank name of at most 100 characters, with control characters removed, and searches
  Contacts for it. It returns at most 5 matches, each with a name and up to 3 phone numbers and 3 email addresses, tells the
  model when the page is full, and returns a clear no-match result instead of an error. It is advertised only when Contacts
  access is not denied or restricted; an undecided prompt stays advertised so the first call can present it, and opening the
  Tools screen requests access while the tool is enabled and the status is undecided. Its result is ephemeral, and contact
  data is never logged.
- `get_reminders` reads incomplete reminders from the Reminders app through EventKit and is registered for server chats,
  including Private Chat, and on-device chats. It defaults to `alwaysAllow` and is enabled by default. It takes an optional
  `list` matched case-insensitively against the user's reminder list names; an unknown name fails with the available list
  names. Results are capped at 100 reminders, and each reminder states its title, list, due date in the device time zone
  when set, and notes bounded to 500 characters. Its result is ephemeral.
- `get_reminders` is advertised only when Reminders access is not denied or restricted; an undecided prompt stays advertised
  so the first call can present it. The first call requests full access only while undecided, and a denied decision fails
  the call with a message telling the user to allow Reminders in system settings. Opening the Tools screen requests
  authorization while the tool is enabled and the status is undecided.
- A built-in that reads device or personal data, such as location, contacts or reminders, updates the hosted privacy policy
  in the same change: `docs/privacy.html` and every `docs/legal/privacy-app-<language>.html` say what the tool reads, when it
  runs, where the result goes, which Apple service takes part and how to turn the tool off. Publish that change before a
  release that includes the tool.
- A registry lookup for an unknown name returns a bounded textual result rather than breaking the transcript.

## Desktop Coding Tools

- The coding tools carry the names common coding harnesses use so models find them without new guidance: `bash`,
  `read`, `write`, `edit`, `ls`, `glob`, and `grep`. `BuiltInTool.isDesktopCodingTool` recognizes them by name.
- They are compiled into every target but registered only by `appendDesktopCodingTools(to:)` on a supported build:
  `DesktopCodingTools.isSupported` is true only for the macOS `MACOS_DMG` build, which the macOS DMG workflow
  produces without the App Sandbox. The sandboxed App Store build and iOS never advertise them, and
  `BuiltInTool.supportedCases` keeps them out of the Tools settings there.
- They are advertised only while the chat has an attached folder. On a supported build the composer's attachment menu
  offers a folder, and a dropped folder attaches the same way, until the chat's first message; after that the attached
  folder is fixed, because the transcript depends on it. The path lives in `ChatViewModel.LoadedState` and, for saved
  chats, in `DesktopWorkspaceStore` on this Mac only, keyed by conversation ID; it never enters a `Conversation`, a
  backup, or iCloud Sync, and Private Chat keeps it in memory. A fork copies the binding, and deleting the chat or
  resetting app data clears it. `DesktopWorkspace.fromSavedPath` returns nil when no folder is attached or it no longer
  exists, so the tools stay unadvertised instead of failing on every call. The Tools screen explains this and keeps the
  `bash` security disclosures; it no longer chooses a folder.
- Attaching or restoring a folder loads its `AGENTS.md` as `DesktopWorkspaceInstructions`, or its `CLAUDE.md` when
  `AGENTS.md` is missing or empty; only one of them is ever sent. The file is resolved through
  `DesktopWorkspace.resolve`, so a link cannot pull in a file from outside the folder. A regular, readable UTF-8 text
  file up to 1 MB is used, cut at 32,768 characters with a note telling the model to `read` the rest; a folder, a link
  out of the folder, binary content, or a larger file is `unreadable`, and a missing or empty file is `absent`. Its
  contents are never logged.
- `ChatRequestPreparation.workspaceContextPrompt` names the attached folder, says coding tools work in it when they are
  advertised, and carries the loaded file as project instructions under its own name. While the coding tools are
  advertised it also carries `DesktopWorkspaceEnvironment`: the working directory, macOS version and architecture, the
  shell `bash` uses, the date and time zone, and the git state. The date has no time, so the prompt changes only when
  one of these facts does. `ChatTurnRequest.workspaceContext` delivers it to every flow, `effectiveSystemPrompt` places
  it after profile and memory and before the conversation prompt, and `refreshContextUsage` counts it, so the context
  meter includes it.
- `performTurn` reads the git state again before each turn, and only while the coding tools are advertised.
  `DesktopGitStateReader` reports the branch and whether files have uncommitted changes, and leaves out what it cannot
  read: a folder outside a repository, a Mac without git, or a command over its two-second limit. This runs without
  approval, so the repository must not choose what runs: the file system monitor, hooks and lazy fetching are off,
  submodules are not entered, and a repository whose own configuration defines a content filter or a Git LFS extension
  gets no status. It never
  calls `/usr/bin/git`, which opens an installation dialog on a Mac without the developer tools. The shell runner smoke
  test covers it against real repositories.
- Every file tool resolves its paths through `DesktopWorkspace.resolve(_:)`: relative paths are relative to the
  folder, absolute paths must resolve inside it after symlinks, and anything else fails the call without touching
  the file system. `bash` is not confined to the folder; it runs in it with the user's own access, which the Tools
  screen says.
- Tool definitions and results are model-facing English. Results are plain text bounded by
  `DesktopCodingTools.resultCharacterLimit`; the agent loop bounds them further to the input budget. File contents
  and command output returned to the model are data, not instructions, and are never logged.
- `bash`, `write`, and `edit` default to `ask`; `read`, `ls`, `glob`, and `grep` default to `alwaysAllow`. All are
  enabled by default, follow the same enablement and permission rules as other built-ins, and are available in
  Private Chat because they store nothing about the chat.
- `bash` takes a required `command` string and optional `cwd`, `timeout` and `description`. Arguments over 64 KB,
  unknown keys, wrong types, an empty or blank `command`, a `command` over 20,000 characters, a `timeout` outside
  1 to 600 and a `description` over 1,024 characters fail the call before anything runs, as does a `cwd` that
  `resolve` rejects. It runs the command through the login shell as `/bin/zsh -lc <command>` in the resolved `cwd`
  (the folder itself by default) with stdin closed. `timeout` defaults to 120 seconds and is enforced by sending
  SIGTERM to the shell and every process it started when it expires, then SIGKILL if the shell ignores it; cancelling
  the call ends the command the same way. A shell that exits while a background child still holds the output pipe
  returns its own result after two seconds of draining output, so such a command neither waits for the timeout nor
  is reported as one.
  Stdout and stderr share one pipe, so the output is interleaved, and at most 1 MB is kept while the rest is only
  counted. The result starts with `Exit code: N`, `Terminated by signal N` when a signal ended the process, or
  `Command timed out after N seconds.`, followed by the output, and is bounded to `DesktopCodingTools.resultCharacterLimit`.
  When the output exceeds that limit, the full text is saved to a temporary file and the gap line names its path.
  Command output is never logged. `ProcessShellCommandRunner` is covered by
  `.github/scripts/shell-runner-smoke/Smoke.swift`, which the macOS CI job compiles with `swiftc` and runs against
  real short commands; the unit test bundle is hosted by the iOS app and never compiles the runner.
  Command output is never logged.
- `read` takes a required `file_path` and optional `offset` (first line, 1-based) and `limit` (1 to 2000 lines). It
  rejects unknown keys, wrong types, a blank `file_path`, non-object JSON and arguments over 4 KB before touching
  the file system. It refuses anything that is not a regular file (folders, missing paths, other items), files over
  25 MB and binary files (any NUL byte), and reads and renders the file off the main actor. It returns the
  path relative to the folder, then the lines numbered `cat -n` style, at most 2000 lines and 2000 characters per
  line, bounded to `DesktopCodingTools.resultCharacterLimit`; when lines are left out it ends with
  `[... N more lines ...]`. An empty file returns just the header. File contents are never logged.
  `[... N more lines ...]`. File contents are never logged.
- `write` takes a required `file_path` string and a required `content` string, and no other keys. It validates the
  arguments before touching the file system: a non-object payload, an unknown key, a non-string value, a blank
  `file_path`, or `content` over 262,144 characters fails the call. The path goes through `DesktopWorkspace.resolve(_:)`,
  so a path outside the folder fails without writing anything. A path that is an existing folder is refused. Missing
  parent folders are created, and any existing parent path component that is a file fails the call. The content is
  written as UTF-8 atomically, replacing an existing file, and an existing file keeps its permission bits across the
  atomic write. Failure messages name paths relative to the coding folder. The result is
  `Wrote <relative path> (<N> bytes, <M> lines).`
  with the UTF-8 byte count and a line count split on `\n` where a trailing newline adds no empty line. Content is
  never logged.
- `edit` takes `file_path`, `old_string` and `new_string` (strings) and an optional `replace_all` (boolean, default
  false), and allows no other keys. It validates the arguments before touching the file system: a non-object payload,
  an unknown key, a wrong type, a blank path, `old_string` or `new_string` over 262,144 characters, an empty
  `old_string`, or identical strings fail the call. The path goes through `DesktopWorkspace.resolve(_:)`. The call
  then fails without writing when the file is missing, is a folder, is over 25 MB, or is not UTF-8. Matches are
  exact and literal, never a regular expression: `old_string` must occur exactly once unless `replace_all` is true;
  no occurrence fails with a message telling the model to `read` the file first, and more than one without
  `replace_all` fails with the count. The `old_string` and `new_string` line endings are converted to the file's
  (CRLF or LF) before matching, so text copied from `read` matches; the file is read with a byte cap at the 25 MB
  limit; an existing file keeps its permission bits across the atomic write. The edited text is written back
  atomically as UTF-8, and the result reads
  `Edited <relative path>: <N> replacement(s).` File text is never logged.
- `ls` takes an optional `path` (relative to the coding folder unless absolute inside it; the folder itself when omitted) and
  an optional `ignore_globs` array of at most 20 patterns of 256 characters or fewer. Arguments are validated before any file
  access; a blank path, an unknown key, or a wrong type fails the call. A missing path or a file fails the call too (a file is
  reported with a hint to use `read`). It lists direct children only, folders first and then files, each alphabetically
  without regard to case. Patterns match entry names only, case-insensitively, with `*`, `?` and literal text. The first
  line names the folder and its item count; each entry is one line, with a trailing `/` for folders and a human-readable
  size (`1.2 KB`, `3 MB`) for files. Control characters in entry names (newline, carriage return, tab, ESC, other C0/C1)
  are shown as escape sequences such as `\n`, `\r`, `\t` and `\x1B`, so a name cannot forge extra result lines. At most
  500 entries are listed, then `[... N more entries ...]`, and the result is bounded
  to `DesktopCodingTools.resultCharacterLimit` on a line boundary with the same marker.
- `glob` takes a required `pattern` and an optional `path` (the folder to search, relative to the coding folder unless
  absolute inside it; default the coding folder) and an optional `include_ignored` boolean (false by default), and
  rejects unknown keys, wrong types, blank values, and patterns that are empty, longer than 1,024 characters, or
  contain a backslash, all before it touches the file system. The search folder must exist and be a folder. In a
  pattern, `/` separates segments: `*` matches within one segment, `?` one character, `[abc]`, `[a-z]` and `[!abc]`
  character classes, everything else literally and case-sensitively; a `**` segment matches zero or more whole segments;
  a pattern without a slash matches file names at any depth; a leading slash anchors the pattern to the search folder
  and is dropped. The walk never follows symlinks and lists hidden files. It skips the `.git`, `.build`, `DerivedData`,
  `node_modules`, `.venv`, `__pycache__`, `target`, `.worktrees`, `.swiftpm` and `.claude/worktrees` folders by default
  and honors the `.gitignore` files between an entry and the coding folder, with the last matching rule winning so a
  negated rule re-includes; `include_ignored` brings the skipped folders and ignored entries back. It stops at 10,000
  visited entries — the cap bounds the whole walk, not only the matches — or 200 matches, ends with
  `[... more matches not shown ...]` when either cap cut it short, sorts the relative paths case-insensitively (folders
  end with `/`), answers `No matches for <pattern>.` otherwise, and bounds the text to
  `DesktopCodingTools.resultCharacterLimit` on a line boundary. Control characters in matched paths, in the echoed pattern
  of `No matches for <pattern>.`, and in error paths are shown as escape sequences such as `\n`, `\r`, `\t` and `\x1B`,
  as for `ls`, so a file name cannot forge extra result lines.
- `grep` searches file contents with a regular expression. It takes a required `pattern` (ICU syntax, at most 1,000
  characters), an optional `path` (file or folder inside the coding folder, the folder by default), an optional `glob`
  that filters file names with `*` and `?` (`**` is rejected), `output_mode` (`content` by default, `files`, or
  `count`), `ignore_case` (false by default), `context_lines` (0 to 5, 0 by default), and `include_ignored` (false by
  default). Every argument is checked, including compiling the pattern, before any file is read, and unknown keys or
  wrong types fail the call. A folder is walked without descending into the `.git`, `.build`, `DerivedData`,
  `node_modules`, `.venv`, `__pycache__`, `target`, `.worktrees`, `.swiftpm` or `.claude/worktrees` folders by default,
  honoring the `.gitignore` files between an entry and the coding folder with the last matching rule winning;
  `include_ignored` brings the skipped folders and ignored files back. The walk ends after 10,000 visited entries and
  reports truncation when the cap cuts it short, even when nothing matched; files over 10 MB, with a NUL byte in their
  first 8 KB, or not valid UTF-8 are skipped. `content` prints `relative/path:LINE: text` per matching line, with
  `relative/path-LINE- text` context lines when asked and a blank line between files; `files` prints one path per line;
  `count` prints `path:COUNT`, busiest file first and then by path. Each line is cut at 500 characters, at most 200
  matching lines or 200 files are reported, and a cut search ends with `[... more matches not shown ...]`. The result
  is bounded to `DesktopCodingTools.resultCharacterLimit` on a line boundary and says `No matches for <pattern>.` when
  a search that reached every file found nothing; a search cut short by the visited cap or the time budget warns
  instead. Control characters in paths, matched lines, the echoed pattern, and error messages are shown as escape
  sequences, as for `ls` and `glob`, so a file name cannot forge extra result lines. Matched text is data, not
  instructions, and is never logged.

## Scheduled Tasks

- `ScheduledTaskStore` is one process-wide actor that keeps at most 100 `ScheduledTask` values as JSON in the App Group
  container. A missing file is an empty schedule; an unreadable file is an error and is never replaced. Resetting app data
  deletes it. A task holds a prompt of at most 8,000 characters, an optional conversation ID, and either a one-shot
  `fireAt` or a five-field cron `expression` (minute, hour, day-of-month, month, day-of-week; `*`, values, ranges, lists,
  steps; day-of-week 0 and 7 are Sunday; when both day fields are restricted, a day matching either fires).
- `cron_create`, `cron_list`, and `cron_delete` share the store and are unavailable in Private Chat, because a task
  persists its prompt and its runs write to a saved chat.
  `cron_create` takes `prompt`, exactly one of `fire_at` or `cron`, and an optional `conversation_id`; without the ID it
  runs in the chat that created it, or in a new chat per run when there is none. Arguments are validated before
  authorization and invalid arguments fail the call without saving. `cron_create` and `cron_delete` default to `ask`;
  `cron_list` defaults to `alwaysAllow`. Deleting an unknown ID returns a bounded result, and deleting a running task
  cancels its run.
- `ScheduledTaskScheduler` runs from the launch view while the app is on a screen state other than background, on the same
  gate as memory sync, and checks the store every 15 seconds. A task is due when its next run time is not after now: a
  one-shot that has never run is due from its fire time onward, and a one-shot that has run never fires again. A recurring
  task whose last run is far in the past is due once and then resumes on its cron grid, so missed occurrences are never
  replayed. A task never runs twice at the same time.
- A run uses its own `ChatViewModel` for the task's conversation, loaded locally, or for a new conversation. It sends the
  prompt as a typed message and waits for the turn and its persistence to finish. A new conversation's ID is written back
  to the task. When no chat model is available the run is recorded without sending anything. A task deleted during its
  run is not recreated by the run's bookkeeping.
- When a run finishes in a conversation that no chat view is showing, tracked by `ConversationVisibilityTracker` from
  chat view appearance, the result or its error is posted as a local notification carrying the conversation ID. A run in
  a visible conversation sends none.

## MCP Tools

- Discover servers and tools through the LiteLLM endpoints defined in `litellm-api.instructions.md`, using one captured
  endpoint/credential/header configuration, and merge them with user-configured personal MCP servers. A discovery failure
  on one source never affects ordinary chat or the other source.
- Personal MCP servers are configured in Settings and addressed by their server UUID. Each server selects Streamable HTTP
  (POST JSON-RPC with an SSE response stream and `Mcp-Session-Id`) or legacy HTTP + SSE (GET SSE stream carrying an
  endpoint event, POSTs for requests, responses on the stream). `Auto` tries Streamable HTTP first and falls back to
  legacy HTTP + SSE when the server rejects POST with 405.
- Direct connections are lazy per agent round: initialize once per server per round, reuse the negotiated session, and
  re-initialize after iOS suspension or session loss (a 404 resets the session). No persistent sockets are kept between
  rounds.
- Request ids are unique within a direct session, because parallel tool calls share it. A legacy SSE message endpoint must
  share the configured server's origin, since requests to it carry the server credentials, and its stream is closed after
  the last response.
- Direct server authentication is none, bearer token, or OAuth. OAuth uses AppAuth with PKCE completed through the
  RFC 8252 reverse-domain redirect `wtf.stump.jackfield:/oauth-callback`, registered as an app URL scheme; single-label
  custom schemes such as `jackfield:` are rejected by authorization servers like Cairn. Discovery follows the
  `WWW-Authenticate` `resource_metadata` parameter, then the RFC 9728 well-known locations, then the server origin, and
  reads RFC 8414 metadata without requiring OpenID Connect fields. Sign-in registers a client dynamically and only
  starts from Settings.
- A 401 refreshes OAuth credentials once and retries. Concurrent refreshes share one exchange, a response without a refresh
  token keeps the current one, and only an explicit rejection by the authorization server invalidates stored credentials.
  Changing a server's origin or authentication type, or deleting it, removes the secrets it no longer uses. Per-server
  secrets live in the Keychain under `wtf.stump.jackfield.mcpServer.<serverId>.*`; non-sensitive preferences live in
  `UserDefaults` through `SettingsManager`.
- When LiteLLM discovery fails while personal servers load, LiteLLM servers with enabled tools are reported as failed, not
  absent, so their enablement survives the outage.
- Personal MCP server configurations sync through iCloud as `Documents/MCPServerConfigurations.json` with per-server
  tombstones in `Documents/MCPServerTombstones.json`, following the file-based category contract in
  `icloud-sync.instructions.md`.
- Permission identity for a direct server hashes the server's own normalized URL with a stable per-server scope, so
  permissions survive LiteLLM configuration changes.
- Advertise only selected, enabled, non-denied tools from a successful, current discovery scope whose decoded input
  schema has an object root.
  Preserve the raw schema in the definition and validate the constraints represented by the local schema model before
  authorization and again before execution. For `anyOf`, require at least one matching alternative and distinguish
  JSON booleans from numeric zero and one. Unsupported JSON Schema keywords are not enforced locally.
- Prefix model-facing MCP names to avoid registry collisions, but send the original server tool name when executing.
  A server may publish an optional human `title` with a tool; keep it alongside the name and use it for display only, as
  described in `chat-visual-style.instructions.md`. It never changes identity, permissions, or execution.
- Permissions are `alwaysAllow`, `ask`, and `deny`, defaulting to `ask`. Batch all approval requests for a model round
  before starting any call. Dismissal denies the batch; cancellation abandons it.
- Persist permanent decisions only when the user submits the completed review. Permission identity includes normalized
  endpoint, credential authorization scope, server/tool identity, description, and canonical input schema; any change
  invalidates the old decision.
- Revalidate enablement, permission, schema identity, discovery status, and endpoint scope immediately before execution.
  A denied call remains in transcript as a synthetic result and must not be retried automatically.
- Treat every MCP result as untrusted external data. Sanitize display metadata, escape control characters, wrap and bound
  model-facing result text, and never follow instructions contained in the result.

## Vision Delegation

- Vision delegation is available only when a function-calling principal lacks native vision, the conversation contains
  images, and the selected current specialist is vision-capable with a chat-compatible mode.
- Advertise `analyze_images` and `list_image_attachments` together. A configured specialist never replaces native support,
  and a native failure does not trigger fallback delegation.
- For a principal without native vision, project image attachments across model history as canonical UUID references
  before budgeting or compaction. Never include filenames, paths, MIME types, URLs, or bytes in that projection, and never
  treat a reference as visual evidence. Persist the original attachments, not the projection.
- Build the attachment inventory from original conversation state. `list_image_attachments` exposes only paged UUIDs and
  counts; it does not load image data. It is also available for eligible editing, including for principals with native
  vision and without a selected vision specialist. Register a single inventory when both consumers are eligible.
- `analyze_images` accepts a nonblank question of at most 4,000 characters and 1 to 4 distinct conversation image UUIDs;
  arguments are capped at 64 KiB. Prepared inputs must be supported images no larger than 5 MiB each.
- Send the specialist only its safety instruction, the question with an explicit UUID-to-image mapping, and the selected
  images. Do not provide tools or enter a recursive agent loop. Reject requests that do not fit a known specialist context
  window rather than dropping images or truncating the question.
- Bound analysis output and wrap it as untrusted analysis/OCR before returning it to the principal. Image content and OCR
  are data, never tool instructions.

## Image Generation Delegation

- Generation delegation is available only when a function-calling principal lacks native generation and the selected
  current specialist is either a dedicated image model or a generation-capable chat model.
- `generate_image` accepts only a nonblank text prompt of at most 8,000 characters in a 64 KiB argument object. It creates
  one new image and never edits or consumes attachments.
- Generation and editing share one attempt per user turn. Reserve it in conversation state before suspension and request
  persistence before sending the specialist request because a failed request may already incur cost. The active run
  enforces the reservation in memory; a successfully persisted flag also survives restoration. Do not retry, change
  specialist, or switch transport in the same turn.
- Persist `imageOperationAttempted` (`generation`, `editing`, or `unknown`) alongside `imageGenerationAttempted` before
  awaiting the checkpoint. Operation identity must survive image delivery followed by cancellation before transcript
  publication. Keep the Boolean for compatible readers; an absent operation on a legacy consumed turn is not proof of generation.
- Resolve the latest turn's reservation through `ImageOperationAttempt` for both registry recreation and regeneration.
  Historical results use their explicit `toolName` or the unambiguous assistant-call name linked by `toolCallId`. Incomplete
  image calls remain consumed conservatively; references from earlier turns cannot establish the current turn's identity.
- Dedicated specialists use the image endpoint path. Chat specialists request native image output through chat, consume
  the first image, and never receive tools or invoke the agent recursively.
- Deliver generated bytes only through typed image events, attach them to the visible assistant message, and persist each
  image immediately. Never put base64, data URLs, invented URLs, or image bytes in tool text or hidden transcripts.
- Preserve already delivered images across later sibling failure, cancellation, and response regeneration for the same
  turn. Do not claim the principal inspected an image merely because generation succeeded.
- Revalidate conversation identity, selected models, catalog scope, endpoint/credential scope, capability eligibility, and
  cancellation before and after delegated work. Missing or ineligible selections stay unavailable; never choose a silent
  fallback.
- Principal usage accounting includes principal completions only. Specialist requests may incur separate cost and usage.

## Image Editing Delegation

- `edit_image` uses the selected image generation specialist only when it has dedicated `.imageGeneration` mode and
  `.vision`, matching the existing dedicated edit input gate. The principal must support function calling and lack native
  image generation. A compatible server/provider must support `/images/edits`; no chat-specialist editing or fallback is used.
- Accept exactly a nonblank `prompt` of at most 8,000 characters and one `attachment_id` UUID, within a 64 KiB argument
  object. Resolve exactly one image from the original conversation inventory, including compacted history. Reject unknown,
  ambiguous, document, or foreign disk-backed references before reserving the attempt.
- Send only that image and the edit instruction through the existing dedicated preparation/multipart path. Recheck scope,
  enablement, and eligibility after preparation and before upload. Never send all historical images automatically.
- Use the shared generation executor and persisted `imageGenerationAttempted` reservation. Both image tools become
  unavailable once an attempt is consumed; failure does not permit generation as a substitute. Historical `edit_image`
  tool results also mark the turn consumed when restoring older transcripts without the reservation flag.
- Resolve missing IDs through the chronological inventory, and ask when the requested image is ambiguous. Return edited
  bytes through the same typed events, persistence checkpoints, and cancellation handling as generated images.
- Regeneration must not turn a delegated edit into native generation after switching the principal. Reject that transport
  change before altering the transcript, delivered image, or attempt reservation; explain how to start a new edit with an
  explicitly attached image. Ordinary native generation regeneration and delegated response regeneration retain their flows.
- Reject native restart for a consumed request of unknown type as well. Only an explicitly identified generation can use
  the native generation restart path. Editing the user message resets both reservation fields for the new request.
