---
description: "Use when changing Jackfield chat messages, attachments, composer, streaming presentation, Markdown, actions, or scrolling, for any chat provider."
applyTo: "{openclient-llm/Shared/Features/Chat/**/*.swift,openclient-llm/Shared/Features/A2A/Views/Chat/**/*.swift,openclient-llm/Shared/Features/Home/Views/*.swift,openclient-llm/Shared/Core/Utils/Markdown*.swift,openclient-llm/Shared/Core/Utils/RenderedMarkdown.swift,openclient-llm-macOS/Views/MenuBarChatView.swift}"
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
  `AgentChatFeed.transcriptItems`.
- Every transcript sits in `ChatTranscriptScrollView`, which applies Scroll Follow. A provider drives it with a
  `ChatScrollState.Snapshot`: which transcript it is, its last item, a revision that advances when a response starts,
  one that advances as content streams, and whether a response is under way.
- Every composer is built from `ChatComposerField`, `ChatComposerSendButton`, `ChatComposerStopButton`, and
  `chatComposerSurface()`. A provider adds only the controls its backend supports; it does not restyle the shared
  ones.
- Take the readable text measure, the activity inset, and the message spacing from `ChatTranscriptLayout` rather than
  repeating their values, and give a new kind of row a `ChatTranscriptItem` case rather than a provider-only layout.

## Chat Shell

- One chat screen renders every provider. The `ChatSession` protocol is what the shell renders: transcript items,
  scroll snapshot, composer state, send and stop, pending question, title, target, and the capabilities the toolbar
  and composer read. `ModelChatSession` wraps `ChatViewModel` and `AgentChatSession` wraps
  `A2ATurnEngine`; neither view model knows about the other's provider.
- The target picker sits in the chat's title area while the chat is empty: one menu with a Models section and an Agents
  section. Agents come from saved A2A agent cards in Settings; with no A2A agents saved, the section is hidden. The
  picker is disabled while its transcript is still loading. Once the chat has a message, the picker is replaced by a
  non-interactive session-title label with tail truncation, so neither model nor agent can change after the chat has
  started and no disabled menu or chevron is shown. In an empty chat, model to model switches in place, with the
  confirmation a chat awaiting its first model choice asks for; choosing an agent starts a new chat, and choosing a
  model from an agent chat also starts a new chat.
- The ellipsis menu includes **Info** for model and agent chats. It opens one shared read-only sheet with local session,
  target, conversation, model, agent, and current-card metadata. Credentials, prompts, attachments, raw payloads, and
  OAuth metadata stay out of the sheet; token usage follows the existing preference. Model chats keep Info available
  while streaming when the other menu actions are suppressed.
- The private toggle sits in the toolbar of an empty chat and locks once the first message is sent, when the chat is
  no longer empty and its first message has decided whether it is saved. Agent chats do not show the toggle, and
  picking an agent turns private off.
- New Chat opens an empty chat with the last target used: an agent chat when the last one was with an agent, and a
  model chat otherwise, which picks up the saved model of its own. With exactly one project on in the drawer, the new
  chat is filed into that project on first save; with none or several on it stays unfiled.
- Only a choice in the picker records the last target: opening a chat, from Recents or as a new one, records
  nothing. A choice that changes the kind of chat is reported to the root, which opens the chat the picker
  started, so the drawer, New Chat and reopening name the chat on screen. The `viewDisappeared` a shell sends
  when it leaves the screen goes to the session its body rendered, never to the session the picker put on
  screen after it: a model chat whose load that event cancels stays loading for good.

## History, Projects And Search

- The chat is the one root on iPhone, iPad and Mac. There is no tab bar, no Settings or Agents tab, and no Mac sidebar
  of destinations. The app opens on an empty chat, with New Chat semantics; choosing another chat from the drawer
  replaces the root, and a private chat fills it too.
- The drawer is `ChatDrawerView`, with the same contents on every platform. On iPhone (compact width) it is a panel
  that slides over the chat's leading edge, opened by the chat's leading toolbar button, labelled Show Chats, or by a
  swipe from the leading edge, and closed by its Close button, by tapping the scrim, with an accessibility escape, or by
  choosing a chat. On iPad at regular width and on Mac it is the `NavigationSplitView` sidebar, in the balanced style,
  260 to 420 points wide and collapsible. The chat's leading button is not shown on Mac, where the window's own sidebar
  toggle serves. While the drawer is open over a chat, the chat is disabled and hidden from accessibility. The
  compact drawer takes most of the width: 360 points, or 86% of the width when that is wider, narrowed to leave 28
  points on a smaller screen, so only a strip of the chat shows beside it.
- Top to bottom the drawer holds: a header, Chats, with a More menu and, when compact, the Close button; the Projects
  as toggle chips; the list; and a bottom bar with the Settings gear, the search field, and New Chat, which is an
  accent-tinted glass circle so it stands out as the drawer's one primary action.
- The More menu offers Select Chats to Move, Export Backup and Import Conversations, and on macOS Refresh, which stands
  in for the pull the list cannot take there. Refresh shows progress in place and ignores repeated requests until the
  manual sync and history reload finish. Automatic sync and background retries do not activate its spinner.
- Projects are toggle chips: several can be on at once. With none on, Recents shows every chat, filed and unfiled; with
  one or several on, it shows their union. Pinned is never filtered. The plus button creates a project, and a chip's
  context menu offers Rename Project and Delete Project. On macOS the chips are drop targets for dragged chats, beside
  an Unfiled chip that files a dropped chat nowhere.
- The list shows a Pinned section, then the Today, Yesterday, This Week and Earlier groups, each under its own header and with
  no header over the groups as a whole: a header that is not aligned with the ones below it reads as a section of its own,
  and the chats under it look filed elsewhere. While a search or a tag filter narrows the list, a Results header stands over
  its groups. Pull to refresh on iPhone and iPad reads the history again.
- Rows have no leading icon outside selection, where every row shows its selection circle. A pinned row carries a small pin at its
  trailing end, so titles share one leading edge.
- The last conversation row in each section omits its bottom separator, which would otherwise double the line the
  next section header draws.
- With no project on, a row names its project after the model or agent line, as secondary metadata. Omit it for unfiled
  chats and once projects are on, because the rows are then already narrowed to them.
- Every row shows the title, then one secondary line with the model or agent name and the date, then its tags, each a
  button that searches for that tag; the last-message preview is gone, and search still matches message text. A2A agent rows name the agent from the added
  agent's card, carry the running and waiting marks, and do not show lifecycle badges because A2A has no session
  lifecycle. A run going on spins, a word instead under Reduce Motion, and a run waiting for the user is a word the
  whole time. Running state is asked only for the agents the history holds chats with, when the list loads and reloads,
  and a row's mark comes from the open agent chat when one holds that context. See `a2a.instructions.md`.
- Tags appear as neutral `#tag-name` labels in conversation rows, the tag filter, the tag editor, and the tagged
  conversations widget. The tag editor has no color picker. Stored tag colors remain unchanged for backup and sync
  compatibility, but are not presented.
- The drawer's search field filters the drawer's list in place by title and by the text of a chat's messages, within
  the projects on. A term that starts with `#` names a tag instead of text: `#work`, or `#"Interface review"` for a
  tag with spaces in its name. A chat matches when it carries every tag named and its title or messages match the
  remaining text. Tapping a tag on a row puts that tag's term in the field in place of what it held, and the list
  narrows to the chats that carry it. There is no separate Search screen, no iPad sidebar search field, and no Mac
  toolbar search: never
  add a search tab, a scope that ignores the projects on, or an expansion to all chats. The search, URL-scheme and
  Shortcuts Search action opens the drawer and focuses its field.
- The search field never waits for the list. The chats are read off the main actor once the typing pauses, a newer search
  replaces one still under way, and the list keeps the last results until the new ones are in. Emptying the field shows
  every chat at once. Turning a project or a tag on narrows the results already found, without another search.
- The tag filter is a menu on the search field, offered while the field is focused, holds text, or a tag already
  filters, and while the scoped chats have tags. It offers All Tags and the tags of the chats in scope; a tag no scoped
  chat has clears the filter. A search with no match shows the system no-results state, and a tag filter with no match
  offers Clear Tag Filter. Closing the drawer keeps the query.
- Call folders Projects in user-facing strings only: New Project, Rename Project, Delete Project, Move to Project,
  Project name, Loading projects..., Projects Unavailable and Empty Project. The model, sync and backup names stay as
  they are.
- Projects have one level and one optional membership per saved chat. The tag filter, the pinned group and the
  activity-date groups are scoped to the projects on. Filing is not activity and must not reorder Recents or remove a
  pin. While projects load the list shows Loading projects..., and a failed load shows Projects Unavailable with Retry.
- The list supports moving one or several chats: Select Chats to Move in the More menu turns rows into checkboxes, and a
  row's Move to Project menu files it or unfiles it, and can create a project while choosing a destination. Dragging
  chats onto a project or Unfiled on macOS does the same. An empty project offers New Chat and Move Chats Here, which
  takes the chats when exactly one project is on. Deleting a project asks for confirmation and leaves its chats
  Unfiled; it never deletes chats. Creating a project with no chats moved turns on just that project.
- Preserve the projects on and the search across the drawer closing, placement changes, and opening a conversation.
- Only a new chat started with exactly one project on inherits that project on first save. Forks inherit their source
  project at creation. External entries and Private Chat do not inherit the projects on; opening a chat never moves it.

## Conversation Layout

- Let transcript rows, including tool-call activity and assistant response rows and their content, use the available width
  in wide windows. Keep the composer within the readable measure; short user bubbles stay sized to their content.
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
- During streaming, `StreamingMarkdown` splits the reply at the last safe block boundary. Finished blocks are rendered as
  they finish and stay the same views when the reply ends; the rest, including an unclosed fence, table or list, is plain
  text. A flush must not render or lay out finished blocks, and the finished reply reuses them through
  `RenderedMarkdownCache`. Paragraphs that follow each other are one block, rendered again when one is added.
- Keep code and other horizontally constrained content readable and selectable without widening the conversation column.
- Present attachments as part of their message or pending composer state. Preserve aspect ratio, recognizable previews,
  loading/failure feedback, and accessible descriptions.
- Images are read and decoded only by `ImageLoader`, off the main actor. A thumbnail is decoded at the size and scale it
  is shown at, upright, into a cache with a limit in bytes, and its placeholder has the thumbnail's size. Thumbnails of
  transient attachments, such as those in Private Chat, are not cached. The preview decodes the full resolution once,
  before it opens; saving, copying, and requests to the model use the original bytes. A remote Markdown image is downloaded
  only by a view that is allowed to show it, and is reused from that cache instead of being downloaded again.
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
  On the Mac build with coding tools, a dropped folder becomes the chat's attached folder the same way.
- On macOS, Command-V in the focused composer of the key window feeds that same queue. Copied file URLs attach their
  supported images and PDFs; otherwise any plain text pastes as text, and only text-free image or PDF data attaches.
  Image and PDF bytes are captured when the shortcut fires, attachments respect the model's image and document
  capability, and every paste the composer does not attach falls through to the text field unchanged.
- On iOS, the composer's text entry is a text view that claims a Paste the text view alone could not insert, and offers
  Paste for such a clipboard in the first place. A claimed paste offers file URLs, or image or PDF data without any text,
  within the model's image and document capability; any other paste is the text view's own and inserts text. The claimed
  providers feed the same decision and queue as macOS. A copied file is readable only during its load and arrives without
  its name, so it is copied to a temporary file: under the provider's suggested name when that names a supported image or
  PDF, otherwise under "Pasted Image" / "Pasted Document" with an extension its bytes justify; other bytes attach nothing.
  A claimed paste that attaches nothing appends any text it carried to the draft. Only the active ViewModel applies the
  prepared results.
- SwiftUI's `.focused` alone moves and follows the keyboard focus of the iOS text entry. The text view's representable never
  changes the first responder or writes the focus binding: a second owner of the focus, or a change of it inside
  `updateUIView`, hangs the app.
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
- Pin the agent's current task checklist above the composer, on its own regular glass surface with 8 pt of separation, in
  model chats and agent chats alike (`ChatTodoPanelView`). Collapsed, which is the default, it is one row with the task
  in progress, or else the next one to do, and the completed and total counts. Expanded, it lists every task with the
  activity feed's checklist rows, up to a bounded height it then scrolls within, keeping the current task in view. The
  choice holds while the checklist changes. A change in the panel's height keeps a followed bottom in view and never
  moves a detached reader.
- Derive the pinned checklist from the transcript and never store it apart (`ChatTodoList`): it is what the latest
  accepted `todos` call carries, a live round's calls included. Running, refused, and denied calls leave it as it was; a
  call that clears the list, or whose accepted list cannot be read, removes it. An unfinished checklist stays across
  turns and reopening; a finished one stays for the rest of its turn and goes with the next user message.
- Preserve draft content and pending attachments across incidental layout or focus changes.
- On the Mac build with coding tools, the attachment menu offers `Folder` while the chat has no message, and the
  attached folder shows as a glass chip above the pending attachments: the folder's name, its full path as help, a mark
  when its `AGENTS.md` or `CLAUDE.md` is sent to the model, and a warning icon when the folder can no longer be found.
  The chip can be removed only until the first message; after that it is read-only, like the model picker.
- The attached-workspace chip and the pending-attachment chips share one chip presentation (`composerChip()`):
  the same small glass pill, padding, and corner radius. Everything stacked above the composer, the chip strips and
  the pinned checklist included, keeps 8 pt below itself and nothing above, so the pieces sit 8 pt apart in any
  combination; the strips align their chips with the composer's 16 pt horizontal inset. The pinned checklist's
  collapsed header uses the chips' caption scale rather than its own larger row height, so the collapsed panel reads
  as the largest member of the chip family, not as a second kind of row. Its tappable area stays 44 pt tall.
- For existing non-private chats, save unsent composer text verbatim after a short pause and flush pending edits when
  leaving the chat or moving into the background. Restore the draft for the opened chat, including after relaunch.
  Read and write drafts off the main thread, in the order asked for, and keep the app from being suspended or quit before
  the last write is on disk. A pause in typing saves the text without committing it into the chat's state, and a chat
  ignores the change notification of its own save. A saved draft that arrives after typing began goes in front of it.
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
- A transcript mounts part of its rows, which `ChatTranscriptWindow` decides: the newest ones when the chat opens, and
  more of them while the reader nears an end of what is mounted. Do not use a lazy stack: it guesses the heights of
  rows it has not built, which moves text, makes jumps miss, and forgets what was opened in a row that left the screen.
- Rows added above the reader never move the text. `ChatTranscriptStack` lays them out into space it reserved, so there
  is no scroll offset to correct during a scroll. The reserve is a guess, corrected only while the text stands still.
  Tell that from the scroll offset: a scroll view does not report the end of every animated scroll.
- Rows stay mounted while someone reads, so expanded rows and selected text survive scrolling. The window starts over
  only for another chat, a new response, or a jump to a row that is not mounted. Such a jump goes through
  `ChatTranscriptWindow.reveal`, which mounts the row first.
- A message shows formatted in its first frame. `RenderedMarkdownCache` keeps the rendered text by message and content,
  within a size limit, and renders a text it does not have while the row is drawn, unless the text is too long to wait
  for. A private chat has a cache of its own, which goes away with it.
- Streamed text draws its own row and nothing else. `ChatViewModel.state` always holds the whole reply, so stopping,
  saving, speech, copying and export read it there, but text that arrives while nothing else changes is not announced
  through it: the live row and the scroll view's bottom-follow read it from `ChatLiveReply`. Any other change, and a
  reply's first thinking, is announced and settles the text into the transcript. The work of one flush must not depend
  on how many messages the chat has. An agent chat does the same with `A2ATurnEngine.blocks`; see `a2a.instructions.md`.
- `ChatTranscriptView` draws the transcript of either kind of chat, `ChatComposerArea` what sits under it, and
  `ChatPresentation` gives a model chat's title area, menus, transcript and checklist a value each. Views of the chat
  shell read those rather than `ChatViewModel.state`, which changes with every part of the chat.
- `ChatTranscriptBuilder` keeps the rows until one of `ChatTranscriptContent.Source`'s fields changes. A
  `ChatMessageRow` is skipped while it is equal to the one on screen, so everything it draws belongs in its `Content`,
  and its actions are one object that lives as long as the chat rather than closures.
- While the reader scrolls during a reply, the live row holds the text it had when the scroll began.
- Use one stable streaming cursor for model and agent responses, separated from the last character by a space; do not
  blink or animate it.
- Keep message identity and row layout stable throughout reasoning, tool execution, answer generation, cancellation, error,
  and completion.
- Present an assistant message's thinking as a collapsible card above the message row, never inside it. Align it with the
  agent round cards, and keep the waiting state in the message row until the answer starts. An assistant's text,
  thinking, cards and notices run the transcript column's full width from its leading edge; only the user's bubbles sit
  on the trailing side.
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
- A round card contains an optional Thinking chip, using the final message's thinking disclosure, and one collapsed row
  per tool call or group of consecutive calls to the same tool, in call order. A row shows a tool symbol, the localized
  built-in name or the sanitized MCP display name, a status symbol, and a chevron. An MCP tool is named by the title its
  server publishes, when that differs from the tool name; otherwise by its raw tool name in a monospaced font. The
  sanitized MCP description is the row's tooltip and accessibility hint. Expanding a row shows the pretty-printed,
  key-sorted Arguments and the stored Result, pretty-printed when it is a JSON object or array with its key order kept,
  as verbatim monospaced selectable text in scrollable fields; never render them as Markdown. Every such field,
  including those in Inspect and MCP approval, aligns short text to the leading edge and stays visible in light and dark
  mode.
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
- A call to a recognized common file tool (`Read`, `Write`, `Edit`, delete, list, or search variants) with a nonblank
  `path`, `file_path`, `filePath`, `filename`, `file_name`, `directory`, or `dir` argument is a file row. Its title is
  the sanitized path in a monospaced font, its symbol identifies the operation, and its accessibility label names the
  localized operation before the path. A recognized file row uses the operation symbol instead of an MCP server brand
  icon. Calls without a usable path and all other MCP or generic calls keep their existing rows. File rows keep the
  standard Arguments and Result fields and any MCP description tooltip.
- A call to the built-in `todos` tool that the tool accepted is a checklist row. Its collapsed title is the tool's
  display name followed by the completed and total item counts, and its accessibility label includes that progress.
  Expanding it shows the checklist the call carries: one row per item with a status symbol for `pending`, `in_progress`,
  and `completed`, completed items struck through, above the stored Result. The checklist comes from the validated
  arguments, so a live round updates as the call completes and a reopened conversation rebuilds it identically. A call
  the tool refused keeps the generic row with its arguments and error result.
- Within a round card, a run of two or more consecutive calls to the same tool is folded into one tool group row
  (`AgentToolGroupView`) with the row presentation: a terminal symbol and "N commands" when every call is a shell call,
  otherwise "N tool calls", and the group's status: running while any call runs, else the outcome all calls share, else
  failed when any failed, else completed. Calls to different tools remain separate rows, and the original call order is
  retained. Expanding a group shows a row per call, indented by the row padding, with each call expandable on its own.
- Tool arguments and results, and fenced code blocks in assistant and user messages, are syntax highlighted with a theme
  that follows the color scheme. Highlighting is display-only: it is limited to a known language or to JSON, is skipped for
  long text, and falls back to plain text whenever it would change a single character.
  Highlighting runs off the main actor in `SyntaxHighlighter`, which alone owns the JavaScript context. Code shows as
  plain monospaced text until its colors arrive; colors never change the font metrics, so the block keeps its size, and a
  result is shown only for the code, language, and color scheme it was made for. Finished text is cached with a limit in
  bytes, and a view body only reads that cache. Text without a language is checked for JSON; a given language is not.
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
- Work out what a call's row shows (outcome, title, checklist, recognized command or file operation) once for its
  arguments and result, and reuse it through `AgentToolCallStateCache`: a finished call is never parsed again while a
  reply streams. Everything a state is made from is part of its `Source`, so a new result or a discovered MCP tool
  always makes a new one. Text that is only copied is built when it is copied.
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
- Group any streamed accessibility announcements; do not announce every fragment. A reply is announced once, when it is
  complete, and does not interrupt other speech.
- Ensure Dynamic Type can reflow messages, metadata, Markdown, attachments, and composer controls without clipping or
  hiding actions.
- Localize all chat labels, status, errors, metadata, and accessibility text; this specification does not define their copy.
