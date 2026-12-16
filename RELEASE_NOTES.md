### Added
- A new kagent section in Settings signs you in to a kagent server with OpenID Connect, using the server URL, sign-in provider and OAuth client ID you enter, and shows who is signed in.
- A new Agents tab in the iPhone and iPad tab bar and in the Mac sidebar lists the agents of the kagent server you are signed in to, with pull to refresh and empty, error and signed-out states; it appears only after kagent sign-in.
- Chat with a kagent agent from the Agents tab: the session is created on the first message, each turn streams over A2A with text, tool calls and results shown like any chat, Stop also cancels the run on the server, a button returns to the latest reply once you scroll away, and a History sheet lists earlier sessions newest first and reopens one from the server.
- A kagent chat now shows the same activity feed as any chat: tool calls grouped into a card per round, the model's thinking, and the Show Agent Debug Details setting. A tool call whose turn ended before it returned reads as skipped instead of running.
- A kagent agent can ask you questions with its `ask_user` tool: they open in the same question sheet as any chat, one at a time, with single or multiple choices, a typed answer or Skip, and a question left unanswered can be answered later from History.
- The `KagentRepository` protocol gains `answerQuestion(sessionID:agentID:request:answers:)`, with a default that fails as unimplemented, and every A2A call now activates kagent's human-in-the-loop and usage extensions with the `a2a-extensions` header.
- A kagent chat shows the tokens each reply used, under the Show Token Usage setting, and dates the messages of a reopened conversation with the server's times.
- The `KagentRepository` protocol gains `cancelTurn(sessionID:agentID:taskID:)`, which returns the state the server left the task in, and `loadTranscript(sessionID:agentID:)`, with defaults that fail as unimplemented, and `streamTurn` now returns mapped `KagentTurnEvent`s instead of raw `StreamResponse`s.
- Stopping a kagent reply that the server had already finished shows the whole reply rather than a cut-off one marked as stopped.
- A kagent chat whose stream closed while the agent kept working, such as when the app went to the background, reloads the session once it is back in front and follows the run with A2A `SubscribeToTask` if it is still going; reopening a session from History follows its running turn the same way.
- On iPhone and iPad a kagent reply keeps streaming for a while after the app leaves the foreground, as a LiteLLM reply does.
- The `KagentRepository` protocol gains `subscribeToTurn(sessionID:agentID:taskID:)`, with a default that fails as unimplemented, and a loaded transcript ends with `turnRunning(taskID:)` when the session's last task is still running.
- A first message to a kagent agent no longer fails when its 60th character is a space: the session title is trimmed after it is cut.
- Onboarding and Settings now say when a server address ends in `/v1`, with a LiteLLM address and an Ollama address as examples.
- A separate speech server in Settings sends dictation and read-aloud to your own OpenAI-compatible speech server, with its own API key, speech-to-text model, text-to-speech model and voice.

- Agent runs now show an activity feed in the chat: a card per round with its thinking and one collapsible row per tool call, where active rows pulse and finished rows fade, with arguments and results on expand.
- Tool call arguments and results and Markdown code blocks are now syntax highlighted with a light and dark theme; a JSON tool result is pretty-printed when expanded.
- A tool call row and the composer's running status now show the title an MCP server publishes for a tool, fall back to a monospaced raw tool name, and show the tool's description as a tooltip.
- The new Show Agent Debug Details setting reveals tool call IDs, raw arguments, per-round token usage, and an Inspect menu with copy for each tool call.
- The new `ask_user` tool lets the assistant pause a response and ask you a clarifying question, with optional choices or a typed answer, when a request is ambiguous; skipping the question makes the assistant answer with its best guess.
- The chat model picker lets you choose a model for an existing conversation or set it as the default for new chats.
- Chats can use the built-in date, time and memory tools.
- The new `search_mcp_tools` function lets any tool-capable model find enabled MCP tools on demand, leaving more context for the conversation.
- The new `set_reminder` tool schedules a local notification on your device after a delay or at a time you name, with a short title and body; it needs notification permission and runs without asking.
- The new `lookup_contact` built-in searches your contacts by name and returns matching names with phone numbers and email addresses, available once contacts permission is granted and allowed by default; its result is ephemeral, so saved conversation history keeps a masked placeholder.
- The new `get_location` built-in reads the device's current location with high accuracy and adds a reverse-geocoded place name, available once location permission is granted; its result is ephemeral, so saved conversation history keeps a masked placeholder.
- The new `get_reminders` tool reads your incomplete reminders from the Reminders app, optionally filtered by list, with each reminder's due date and notes; it needs Reminders permission and runs without asking, and its result is ephemeral, so saved conversation history keeps a masked placeholder.
- A Skill Hub browser in Settings > Skills lists the LiteLLM Skill Hub catalog with search, tag filtering, sorting, and load-more pagination, and shows each skill's metadata, keywords, download count, and rendered SKILL.md.
- Skill Hub skills can be installed from their detail screen, which copies the skill to the server's skills so it can be turned on in Manage Skills.
- Skill Hub entries that point to a repository instead of holding a skill's files now show their source and explain why they cannot be installed.
- Debug logs report model catalog and chat inference failures.
- Debug logs report Keychain failures with their status code.
- The new `cron_create`, `cron_list`, and `cron_delete` tools let the assistant schedule a prompt to run once or on a recurring schedule; while the app is open, due tasks run in their chat and post the result as a notification when you are not looking at it.
- Shift-Return now inserts a line break in the macOS chat composer, just like Option-Return.
- Command-V in the macOS chat composer attaches a copied image or PDF, or image and PDF files copied in Finder; text pastes as before.
- Sent messages now display Markdown formatting, including lists, code blocks, and tables, just like assistant replies.
- Memory Cloud mirrors your memories to your LiteLLM server under a namespace you choose, so they follow you across devices and can be shared between teams. Enable "Sync memory to LiteLLM" in Settings once your server is detected as LiteLLM.
- The Settings screen now includes a Skills section for loading, uploading, enabling, and deleting skills from a LiteLLM server.
- Enabled skills accompany chat completions, and files produced by the LiteLLM sandbox appear as attachments on assistant messages.
- Settings links to the privacy policy, the terms of use, the source code, the license, and the original OpenClient project.
- Personal MCPs connect the app directly to MCP servers without a LiteLLM intermediary, using MCP JSON-RPC 2.0 over Streamable HTTP or legacy HTTP + SSE with lazy per-round connections that re-initialize automatically after suspension or session loss.
- The new Settings section "Personal MCPs" manages direct servers with a display name, URL, transport, and authentication (none, bearer token, or OAuth), offers a per-server Test Connection, and reuses the MCP tool sheet for per-server tool enablement and execution permissions.
- OAuth 2.1 sign-in for personal MCP servers uses AppAuth with PKCE and the reverse-domain redirect `wtf.stump.jackfield:/oauth-callback`, honors `WWW-Authenticate` challenges on 401, discovers authorization server metadata, refreshes tokens with rotation, and invalidates credentials when refresh fails; per-server secrets are stored in the Keychain.
- iCloud synchronization now includes personal MCP server configurations and their per-server deletion tombstones, alongside conversations, memory, and prompt templates.
- When Jackfield detects a LiteLLM server, the Send Chat ID header is now enabled automatically with x-litellm-session-id, the only header name LiteLLM respects for per-conversation identity.

- The token count under each assistant response now also shows the generation speed measured by the app, such as `110 tok/s`, when the server reports token usage.

### Changed
- Shell tool calls such as `Bash`, `shell` or `run_shell_command` now show what they ran in the activity feed: a terminal symbol, the call's description or its command as the row title, and on expand the command highlighted as Bash and the output as plain text instead of JSON.
- The kagent chat folds consecutive tool calls into one collapsible row, such as "12 commands", with the group's status, so a long run of tool calls no longer fills the transcript.
- Leaving a kagent chat no longer abandons it: going back to the agent list, opening another agent or another page of the app keeps the chat and its streaming reply, and returning to the agent shows the same chat.
- New Chat and opening another kagent session no longer stop the agent's run on the server; only Stop does.
- Settings is now a short root list on iPhone, iPad and Mac: App Icon, then Server, iCloud Sync, Agents, Personalization, Tools, Skills, General and Support & About, each opening a page that holds its settings; the Server, iCloud Sync and Agents rows show their current status, and the Agents tab's shortcut opens Settings > Agents.
- Conversation search on iPhone and iPad moved from its own tab into Chats: the history's toolbar Search button opens it, and the iPad sidebar's search field still does when the sidebar is visible.

- The app is now Jackfield, an independently maintained fork of OpenClient by Arturo Carretero Calvo, with a new logo, app icons, launch animation, and menu bar icon.
- The app uses the `wtf.stump.jackfield` bundle identifier, its own App Group and iCloud container, and the `jackfield://` URL scheme, so it installs alongside OpenClient and does not read its data.
- Server settings and iCloud data are now stored under Jackfield’s own identifiers. Earlier Jackfield test builds need their server details entered again.
- The Mac app’s copyright line credits both Arturo Carretero Calvo and Joe Stump.
- Jackfield asks for an App Store review far less often: closing a chat no longer triggers the request, and the app now waits for at least 10 positive moments over a week of use, then asks at most once per version and no more than every 120 days.
- The privacy policy and terms are rewritten for Jackfield in all ten languages.
- Intermediate tool rounds, previously hidden, now appear as collapsed cards in existing conversations when they are reopened.
- The model's thinking now appears above its message, lined up with the agent activity cards, instead of inside the message.
- The Skills settings section now opens a dedicated management sheet, keeping the main Settings screen compact like the MCP servers and Tools sections.
- Skill-enabled chats request complete completions and re-emit them as chunks, so the LiteLLM sandbox loop runs and sandbox-generated files are returned reliably.
- Enabled skills persist under the server authorization scope they were saved with, so switching servers or rotating credentials starts from a clean selection.
- Context compaction and delegated image analysis run without the skill container, keeping internal operations free of skill injection.
- Sent messages now display Markdown formatting, including lists, code blocks, and tables, just like assistant replies.
- Read Aloud now uses one control that shows a spinner while audio is prepared, Pause while playing, and Play to resume, without status text that wrapped the message footer.
- Listening to a message again replays its audio without synthesizing it again; regenerating the response discards that audio.
- Message footer controls, including Read Aloud, Regenerate, the timestamp, and the actions menu, now sit closer together.

### Removed

- The Tip Jar, RevenueCat, Votice feedback, and confetti are gone, along with their network requests.
- Remote Config is gone, including remote banners, What’s New cards, forced updates, and update prompts.
- The Rate the App row and links to the original author’s App Store listing, website, and social accounts are gone.
- On-device models are gone: Models has no On Device section, models are no longer downloaded, and text chat runs on the server you pick. Models downloaded by earlier builds are removed from disk.

### Fixed
- The welcome screen, the local network prompt and the MCP empty state describe the server you host, not models on the device, in all ten languages.
- Requests to a server address that ends in `/v1` no longer repeat `/v1` in paths such as the audio, memory and skills endpoints.

- LiteLLM servers that no longer report their version in the public health check are recognized as LiteLLM again.
- Tool arguments in the MCP approval prompt keep their background in dark mode and align short text to the left.
- Skill-generated files validate their content with magic-byte sniffing, respect a shared size limit, and carry text-based documents such as CSV, JSON, and Markdown into the model context instead of being silently dropped.
- Deleting a skill in Settings asks for confirmation, because it removes the skill from the LiteLLM server for everyone.
- A final agent response containing only generated files completes the turn without an extra follow-up request.
- The OpenAI logo now appears in white in Dark Mode so it stays visible in the Models list and model details.
- The server tools button now has a glass background and more space above the message field for easier reading while scrolling.

### Security

- Choosing a model for a chat requires confirmation that earlier messages and attachments may be sent to the server.
