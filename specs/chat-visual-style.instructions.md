---
description: "Use when changing Jackfield chat messages, attachments, composer, streaming presentation, Markdown, actions, or scrolling, for any chat provider."
applyTo: "{openclient-llm/Shared/Features/Chat/**/*.swift,openclient-llm/Shared/Features/Kagent/Views/Chat/**/*.swift,openclient-llm/Shared/Core/Utils/Markdown*.swift,openclient-llm/Shared/Core/Utils/RenderedMarkdown.swift,openclient-llm-macOS/Views/MenuBarChatView.swift}"
---

# Jackfield Chat Visual Style

## Scope

- This specification defines stable chat-specific behavior. A deliberate change to that behavior must update this file in
  the same change.
- Apply `design-ui.instructions.md`. Use the Chat implementation only for concrete controls, symbols, strings, spacing, and
  navigation details not specified by either contract.
- Keep the conversation content-first, readable, and visually stable during updates.
- This contract covers every chat provider: the LiteLLM chat and a kagent agent's chat. `kagent.instructions.md` adds
  only what is particular to kagent.

## Shared Transcript And Composer

- Every chat provider shows its conversation through the same views. A provider adapts its own transcript into
  `ChatTranscriptItem`s (messages, round cards, thinking that stands on its own, and notices); `ChatTranscriptList`
  lays them out and draws all but the messages, which the provider draws with `MessageBubbleView` and the message
  actions it supports. The LiteLLM chat's adapter is `ChatMessageListState.items`; kagent's is
  `KagentChatFeed.transcriptItems`.
- Every transcript sits in `ChatTranscriptScrollView`, which applies Scroll Follow. A provider drives it with a
  `ChatScrollState.Snapshot`: which transcript it is, its last item, a revision that advances when a response starts,
  one that advances as content streams, and whether a response is under way.
- Every composer is built from `ChatComposerField`, `ChatComposerSendButton`, `ChatComposerStopButton`, and
  `chatComposerSurface()`. A provider adds only the controls its backend supports; it does not restyle the shared
  ones.
- Take the column width, the avatar inset, and the message spacing from `ChatTranscriptLayout` rather than repeating
  their values, and give a new kind of row a `ChatTranscriptItem` case rather than a provider-only layout.

## Chat Shell

- One chat screen renders every provider. The `ChatSession` protocol is what the shell renders: transcript items,
  scroll snapshot, composer state, send and stop, pending question, title, target, and the capabilities the toolbar
  and composer read. `ModelChatSession` wraps `ChatViewModel` and `KagentChatSession` wraps
  `KagentChatViewModel`; neither view model knows about the other's provider.
- The target picker sits in the chat's title area: one menu with a Models section and an Agents section. Agents come
  from the signed-in kagent server; while kagent is signed out, the Agents section offers sign-in instead of an empty
  list, and with no kagent server configured the section is hidden. Model to model switches in place, with the
  confirmation a chat awaiting its first model choice asks for; choosing an agent always starts a new chat, whose
  kagent session the first message creates; choosing a model from an agent chat also starts a new chat. In an empty
  chat, either choice just sets the target.
- The private toggle sits in the toolbar of an empty chat and locks once the first message is sent, when the chat is
  no longer empty and its first message has decided whether it is saved. Agent chats do not show the toggle, and
  picking an agent turns private off.
- New Chat opens an empty chat with the last target used: an agent chat when the last one was with an agent, and a
  model chat otherwise, which picks up the saved model of its own.

## History And Folders

- Chats starts in All Chats, which includes filed and unfiled conversations. On iPhone and on iPad without a visible
  tab sidebar, the history's leading toolbar button opens a folder drawer. Selecting a scope closes the drawer. Keep
  the button at the history root, including empty states; never replace Back or intercept its edge gesture inside a chat.
- When the iPad tab sidebar is visible, show the folder choices directly there instead of offering the drawer. Preserve
  the scope and open chat across placement changes; do not add a folder tab, duplicate histories, or scope global search.
- On macOS, Chats and the collapsible Folders section in the main sidebar select the scope of the existing detail pane.
  Opening a chat preserves its sidebar selection. Create folders from the section header, rename or delete them from
  their context menu, and move chats using the existing move menu or by dropping them onto a folder or Unfiled.
- On macOS, use the Models toolbar refresh button for Chats. Show progress in place and ignore repeated taps until
  the manual sync and history reload finish. Automatic sync and background retries do not activate the button spinner.
- In All Chats, show the folder icon and name after the date as secondary row metadata. Also identify filed chats in
  global search results. Omit this metadata for unfiled chats and when browsing a single folder.
- Every history row shows the title, then one secondary line with the model or agent name and the date; the
  last-message preview is gone, and search still matches message text. Agent rows carry the running and waiting marks
  and the lifecycle badge the agent's session list shows: a run going on spins, a word instead under Reduce Motion,
  and a session that is not plainly ready gets its state or its operation's name as a badge. Running state is asked
  only for the agents the history holds chats with, and a row's mark comes from the open chat when the Agents tab
  holds one.
- Search has no tab of its own on iPhone or iPad: the Search screen shows in the Chats tab, over the history, which
  stays alive underneath so an open chat and the list's position survive a search. With the iPad tab sidebar visible,
  the sidebar's search field opens it. Without the sidebar, the history's trailing toolbar Search button opens it and
  the Search screen presents and focuses its own field. Closing that field, opening a result, or choosing a tab or a
  folder returns to Chats; an open search keeps its query across placement changes. The Search screen tells its host
  the search ended from `isSearching`, not from the `isPresented` binding, which also falls back when a presentation
  is refused. The tap gesture that takes the focus from the sidebar's field is enabled only with the sidebar: over a
  search the screen presents itself it swallows the taps on the results.
- The dedicated Search screen shows no results for a blank or whitespace-only query. Results use the same date and
  folder presentation as Chats, without model or tag badges.
- Folders have one level and one optional membership per saved chat. Scope the existing tag filter, pinned group and
  activity-date groups to the selected folder. Filing is not activity and must not reorder Recents or remove a pin.
- Preserve the history scope per scene when opening a conversation, returning from search, or adapting iPad layout.
  Global search results include the folder name when present; an in-list search on Mac can expand to all chats.
- The list supports moving one or several chats, creating a folder while choosing a destination, renaming folders, and
  deleting a folder with confirmation. Deletion leaves its conversations unfiled; it never deletes conversations.
- Only a new chat explicitly started within a folder inherits that destination on first save. Forks inherit their source
  folder at creation. External entries and Private Chat do not inherit the visible folder; opening a chat never moves it.

## Conversation Layout

- Keep messages in an adaptable readable column: use available compact width without allowing lines to become excessively
  long in wide windows.
- Distinguish roles through stable composition rather than duplicated decoration.
- Present user messages on the trailing side in accent-tinted glass with legible foreground content.
- Present assistant messages on the leading side without a message bubble; rendered content sits directly in the
  conversation column.
- Keep message metadata visually secondary but available on touch, keyboard, and pointer platforms. Do not make timestamps,
  usage, status, or other meaningful metadata hover-only.

## Message Content And Attachments

- Render sent user messages and completed assistant responses through the same `RenderedMarkdown` pipeline and block
  views, including the same remote image restrictions. Support headings, paragraphs, emphasis, links, lists and task
  lists, quotations, rules, code, tables, images, footnotes, and the supported inline subscript and superscript forms.
- Keep short user bubbles sized to their content. Apply Markdown only for display; composing, editing, copying the
  whole message, sharing, and sending to the model use the source text.
- During streaming, favor immediate stable text over repeatedly reparsing final Markdown. Switch to final Markdown when the
  response completes.
- Keep code and other horizontally constrained content readable and selectable without widening the conversation column.
- Present attachments as part of their message or pending composer state. Preserve aspect ratio, recognizable previews,
  loading/failure feedback, and accessible descriptions.
- Do not invent attachment types, previews, or controls that the current capabilities do not support.
- Pending image attachments show actual thumbnails, previews, filenames, and removal controls. Photo Library selection
  accepts multiple images in selection order; load and prepare them sequentially, block sending until preparation finishes,
  report failed items while retaining successful ones, and discard completions for a different conversation.
- Scope the preparation queue and counter to a generation. Conversation changes, initial-data reloads, app-data resets,
  and view disappearance cancel and detach the old queue without waiting for an uncooperative loader. Stale completions
  cannot change the active counter or draft, and suspended loaders must not retain the ViewModel.
- Drag-and-drop registers provider loaders synchronously with that same queue before requesting bytes. Text, images, PDFs,
  and file URLs are loaded in order, scoped to the originating context, and block sending while pending. Drop loaders must
  not capture the view or its callbacks across suspension; only the active ViewModel applies their prepared results.
- On macOS, Command-V in the focused composer of the key window feeds that same queue. Copied file URLs attach their
  supported images and PDFs; otherwise any plain text pastes as text, and only text-free image or PDF data attaches.
  Image and PDF bytes are captured when the shortcut fires, attachments respect the model's image and document
  capability, and every paste the composer does not attach falls through to the text field unchanged.
- Conversation images offer `Attach Again` through their context menu and an accessible visible control when image input
  is allowed and streaming is idle. Reattachment prepares a new pending attachment with a fresh UUID and leaves the source
  message and draft text intact. Resolve the action using both source message ID and attachment ID, so valid shared image
  UUIDs across messages remain reusable. Private Chat retains its existing in-memory storage behavior.

## Message Actions

- Expose actions only when they are valid for the message state, role, content, platform, and enabled capability.
- Preserve access to implemented actions through the interaction patterns already used by each platform; do not rely on
  hover or an undiscoverable gesture as the only route.
- Keep destructive message or conversation actions confirmed according to the general UI specification.
- Action feedback must not shift message content or obscure streaming state.
- Read Aloud allows one reading per chat through a single icon control in the message footer: Listen when idle, a
  spinner while audio is prepared (tapping it stops the reading), Pause while playing, and Resume while paused. Phase
  status is exposed to accessibility, never as visible footer text, so the metadata row does not wrap. A pause holds
  the current clip and keeps the reading active; if a clip cannot resume, the reading ends.
- Synthesized clips are cached in memory per message for the exact text, model, and voice, so listening again replays
  without new synthesis. Regenerating a response discards its cached audio, and changing conversations clears the cache.
  Stopping, selecting another message, leaving the chat, or removing or changing the spoken text invalidates pending
  synthesis and playback; late results and errors cannot affect a newer reading. Sending a new turn keeps an unchanged
  message's reading active. A playback failure restores Listen and presents a localized error. On iOS, playback must
  not take over a session owned by microphone capture or deactivate a session another operation is using.
- Read only completed responses. A segmented reply remains one reading: play its clips in order, keep Stop available
  between clips through the preparing spinner, and show preparing if the previous clip finishes before the next audio
  is ready. A failure preparing the next clip does not cut short the one already playing.

## Composer

- Keep the composer anchored to the conversation and clear of the keyboard and safe areas.
- Adapt its arrangement as text, attachments, tools, speech, and available width change; do not force one fixed horizontal
  layout across iPhone, iPad, and macOS.
- Let text entry grow within the feature-defined bounds while keeping primary controls reachable.
- On macOS, Return sends the message. Shift-Return and Option-Return insert a newline at the current selection.
- Reflect action availability explicitly. Sending, stopping, attaching, speaking, and tool-related controls must match the
  current model selection, input, permission, capability, and streaming state.
- Present the server-tools control on its own regular glass pill above the composer, with 8 pt of separation.
  Tint the enabled control with the accent color and let server names wrap.
- Preserve draft content and pending attachments across incidental layout or focus changes.
- For existing non-private chats, save unsent composer text verbatim after a short pause and flush pending edits when
  leaving the chat or moving into the background. Restore the draft for the opened chat, including after relaunch.
  Clear it on accepted send or explicit erasure; rejected sends retain it. Only text is persisted, separately from
  messages. New chats before their first message and Private Chat keep their composer in memory.
- Audio recording has a cancellable starting state while microphone authorization is pending. Show the recording
  indicator only after capture starts successfully, and measure duration from the recorder rather than wall-clock time.
- Starting, recording, and transcribing block duplicate starts, sending, and app handoff. Recording failures and
  interruptions restore the composer with a localized, actionable error; stopping or cancelling releases capture resources.
- Conversation changes, initial-data reloads, app-data resets, and view disappearance cancel the entire audio operation.
  Permission and transcription completions from an invalidated operation cannot affect the current conversation or draft.
  A transcription must not overwrite draft edits made while it was pending.
- Local Apple speech recognition waits for a final result or error, resumes its caller once, and cancels the underlying
  recognition task when its caller cancels.

## Streaming Stability

- Agent text/vision deltas use the shared grouped-update buffer. Flush before completion, failure, or transcript/image
  checkpoints. Discard buffered provisional text when the agent discards a round; preserve attachments and token usage.

- Show an immediate, localized waiting state until content arrives, then transition to the streaming presentation.
- Group streamed UI updates rather than publishing every token independently; the exact debounce interval is an
  implementation detail. Do not add per-token container animations, repeated Markdown layout, or lazy-row behavior that
  destabilizes scrolling.
- Keep message identity and row layout stable throughout reasoning, tool execution, answer generation, cancellation, error,
  and completion.
- Present an assistant message's thinking as a collapsible card above the message row, never inside it. Align it with the
  agent round cards, and keep the waiting state in the message row until the answer starts.
- Finalization must remove transient streaming presentation and render the final assistant Markdown without losing content.
- When a background task ends while generation is still active, retain the visible assistant message, including an empty
  placeholder, and mark it as interrupted. Present that status separately from model content and keep it when reopening a
  successfully saved conversation. Private Chat retains it only in memory. The system callback can also indicate user
  cancellation through the system activity; do not claim that a timeout caused it.
- Offer an explicit retry on the last interrupted response, including responses with no text. Revalidate the message ID,
  idle generation, selected model, composer availability, and handoff state when invoked. Reuse response regeneration and
  its rules for tool transcripts, image reservations, attachments, and current effective model configuration. Never retry
  automatically or describe a retry as resuming the original request.
- A background task ending during final persistence must not mark an already completed or failed generation as interrupted.
  Ordinary stop, navigation, and authorization/configuration cancellations do not imply a background-task interruption.
- Only record observed interruptions. Do not infer them from legacy empty messages or synchronize a device's live execution
  state as if it were a completed interruption. A process termination without a callback or before the final save may leave
  only the preceding checkpoint.

## Agent Activity Feed

- Present each persisted assistant tool-call message as a collapsed round card in the assistant content column, in
  transcript order between the user message and the final answer. Never render the round's model-facing `content` or its
  `role: "tool"` messages as ordinary bubbles.
- A round card contains an optional Thinking chip, using the final message's thinking disclosure, and one collapsed row per
  tool call in call order. A row shows a tool symbol, the localized built-in name or the sanitized MCP display name, a
  status symbol, and a chevron. An MCP tool is named by the title its server publishes, when that differs from the tool
  name; otherwise by its raw tool name in a monospaced font. The sanitized MCP description is the row's tooltip and
  accessibility hint. Expanding a row shows the pretty-printed, key-sorted Arguments and the stored Result, pretty-printed
  when it is a JSON object or array with its key order kept, as verbatim monospaced selectable text in scrollable fields;
  never render them as Markdown. Every such field, including those in Inspect and MCP approval, aligns short text to the
  leading edge and stays visible in light and dark mode.
- A call to a shell tool is a shell row. A tool is a shell tool when its name, lowercased and without a `server__`,
  `namespace.`, or `path/` prefix, is one of `AgentShellCommand.toolNames` (`bash`, `shell`, `run_shell_command`,
  `execute_command`, `exec_command`, `run_terminal_cmd`, and similar), and its arguments carry the command as a string
  or an argument vector under `command`, `cmd`, `script`, `command_line`, or `commandLine`. Any other call, including a shell tool
  without a command, keeps the generic row. A shell row shows a terminal symbol and, as its title, the call's
  `description` or `explanation`, or else `$` and the command's first line in a monospaced font, both sanitized like an
  MCP name; its accessibility label names the tool before the title. Expanding it shows the Command highlighted as Bash,
  the other arguments when there are any, and the Output: the result's text unwrapped from a `result`, `output`,
  `stdout`/`stderr`, `text`, or MCP text `content` wrapper, with terminal escape sequences removed and pretty-printed when it is
  a JSON object or array. A result that is none of these is shown whole. Its menu copies the command and the output,
  with control characters escaped like the fields that show them.
- A call to the built-in `todos` tool that the tool accepted is a checklist row. Its collapsed title is the tool's
  display name followed by the completed and total item counts, and its accessibility label includes that progress.
  Expanding it shows the checklist the call carries: one row per item with a status symbol for `pending`, `in_progress`,
  and `completed`, completed items struck through, above the stored Result. The checklist comes from the validated
  arguments, so a live round updates as the call completes and a reopened conversation rebuilds it identically. A call
  the tool refused keeps the generic row with its arguments and error result.
- A run of consecutive tool calls may be folded into one tool group row (`AgentToolGroupView`) with the row
  presentation: a terminal symbol and "N commands" when every call is a shell call, otherwise "N tool calls", and the
  group's status: running while any call runs, else the outcome all calls share, else failed when any failed, else
  completed. Expanding it shows a row per call, indented by the row padding. Round cards do not fold their calls.
- Tool arguments and results, and fenced code blocks in assistant and user messages, are syntax highlighted with a theme
  that follows the color scheme. Highlighting is display-only: it is limited to a known language or to JSON, is skipped for
  long text, and falls back to plain text whenever it would change a single character.
- Thinking chips and tool rows share one row presentation: a uniform solid rounded fill (not glass) and the same
  height, padding, and chevron. While a row is active (a call running, or the final message still reasoning) its symbol
  is fully opaque in the accent color, its title in the primary color, and the symbol pulses gently (not under Reduce
  Motion). When it finishes, the symbol and title fade to a lighter accent; status symbols keep full strength.
- Adjacent activity rows keep the in-card row spacing, including across consecutive round cards and into the final
  message's Thinking chip. Other list items keep the regular message spacing.
- Show a spinner while a call is running. Distinguish completed, failed, denied, and skipped calls by symbol and
  accessibility label, never by color alone. Infer the outcome from the stored result text, removing the untrusted-tool
  envelope first; treat it as best effort and never change what the model receives.
- While a round executes, render its live round in the same position from the live tool events, with the next round index.
  When the round's transcript is appended, the persisted round replaces the live one without reordering rows. Live rows
  exist only for calls that were authorized and started; denied and budget-rejected calls appear when the transcript lands.
- Derive round cards only from persisted messages, so reopening a conversation rebuilds the feed identically and existing
  conversations gain it without migration. After an interruption, stop, or regeneration, show whatever transcript exists.
- Round cards carry no message actions and are never read by Read Aloud. Web search sources keep merging into the final
  message's sources disclosure.
- With `Show Agent Debug Details` enabled in Settings, rows additionally show the tool call ID and raw argument JSON, the
  card shows its round index and per-round token usage, and each row offers an Inspect menu with every stored field and a
  copy action. Per-round token usage is transient and unavailable after the chat is reopened. Keep these payloads behind the
  setting, off by default, because tool arguments and results can contain sensitive data and control characters.
- Expose each row to assistive technologies as a button labelled with its tool name and status.
- Present a pending `ask_user` call as a modal question in the same forms as tool approval: a compact overlay in narrow
  contexts and a sheet otherwise. Show the question as verbatim text, choices as buttons that answer immediately, and an optional
  free-text field with Send. The composer reports that the assistant is waiting for an answer; Skip Question returns no answer and
  Stop Response cancels the run. The answered call then appears in its round card like any tool call.
- Treat a started live round and an appended round transcript as streamed content for scroll follow, so new rows stay
  visible while following the bottom and never move a detached reader.

## Scroll Follow

- Follow the bottom for initial entry and active responses only while follow mode is attached.
- Detach immediately when the user deliberately reads history, preserve their position, and expose an explicit route back
  to the latest content.
- Resume follow when that route is used or a new response starts.
- Drive automatic positioning from semantic chat and scroll phases, not from message visibility or continuously changing
  geometry. Visibility may inform presentation such as date context, but not automatic scrolling.
- Preserve the main conversation's native scroll and keyboard-dismiss behavior. Horizontal code, table, and attachment
  scrollers may hide indicators when their content and interaction remain discoverable.

## Chat Accessibility

- For new or materially changed message presentation, maintain a logical reading order and expose the meaningful role,
  content, state, and available actions to assistive technologies without duplicating the full visual tree.
- Group any streamed accessibility announcements; do not announce every fragment.
- Ensure Dynamic Type can reflow messages, metadata, Markdown, attachments, and composer controls without clipping or
  hiding actions.
- Localize all chat labels, status, errors, metadata, and accessibility text; this specification does not define their copy.
