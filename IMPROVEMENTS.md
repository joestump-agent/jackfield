# Improvements

This file tracks optional follow-up work that is not part of the current project contract. Specifications must describe
supported behavior and invariants, not pending improvements.

## Networking

- Refuse cross-origin redirects on A2A streaming SSE requests when carrying a bearer token or API key credential.

## Chat Providers

- Give the transcript a provider-neutral message type, so a kagent message is no longer a `ChatMessage` the engine
  builds from an `AgentChatBlock` under a UUID it keeps for the block's id.

- Give the kagent chat a turn engine behind `ChatTurnEngine`, as issue #191 planned, so a kagent turn starts, stops and
  resumes through the same protocol seam a model chat uses instead of `A2ATurnEngine`'s own path.

## A2A Agents

- Reattach to a running turn with A2A `SubscribeToTask` after a dropped stream.

- Reload the transcript after a steer whose cancel finds the run already completed: the steer bumps the turn before its
  cancel is answered, so `stopRun` skips the reload and the partial reply stays until the next transcript read.
  The same goes for a message sent right after Stop, whose cancel answers that the run completed: the partial reply
  is kept there too.

- Send a notification when a kagent turn finishes in the background, as the LiteLLM chat does, and back off between a
  chat's automatic catch-ups instead of stopping after `A2ATurnEngine.maximumAutomaticResumes`.



- Show the parts of a turn the chat drops today: files (`raw` and URL parts) and the structured output of an agent
  with an output schema.

- Approve or reject the tool calls a kagent agent asks permission for, and open the URL a tool elicits, under the
  human-in-the-loop extension the chat already activates for `ask_user`. The chat reports both as unsupported today.

- Confirm against an agent whose model reports thinking that kagent marks those parts with `kagent.dev/a2a/thought`
  on the stream and in stored tasks; the reference deployment's agents sent none.

- Answer an agent that parks `input-required` or `auth-required` (questions and tool approvals) instead of telling the
  user to start a new chat.

- File a new agent chat into the folder that was on screen when New Chat was tapped, the way a model chat inherits
  its placement: the mirrored conversation's first save carries no creation placement, so an agent chat started
  inside a folder lands unfiled.

- Leave a failed or going-away kagent session out of what Recents counts as running. The history reads only
  `activeSessions(agentID:)`, which knows tasks and not session lifecycle, so an agent chat whose only unfinished task
  sits in a `failed` or `deleting` session shows a spinner in Recents where the chat itself shows the session's
  lifecycle badge and no mark.

- Redact or remove the short undecodable SSE payload preview currently emitted by `ChatRepository` debug logging.

- Coalesce the Chats history's reloads of `.conversationDidUpdate`: a burst of agent chat writes in one run loop each
  reload the list and ask the server again. The open chats' reconcile already posts once for many bindings.

- Write the widget snapshot once per burst of conversation saves instead of after each one. An agent chat now saves
  its conversation when its session is created, at each turn's end, and after each transcript reload.

- Merge the messages of two conversations bound to one session before removing the shorter one, instead of keeping
  the longer one as it is.

- Resolve a Chats history row's bound session before its chat is built, so the history and the open agent chats
  can never hold two chats for one session in the moment before the binding is read.

- Keep a tool call's block id across a round trip through the local copy for messages written before `agentSourceID`
  existed (messages that carry it already seed their rows under it), so a chat that opens offline and sends before the
  server's transcript arrives does not write its seeded tool rows under new message ids.
- Bridge a message written before `agentSourceID` existed to its transcript row once, by role and content, so the
  first reopen of an existing agent chat keeps its message ids and times instead of writing them again under new
  ones.



- Drop a chat the Chats history opened once its view is gone and no open chat holds its session. The
  open-chats owner keeps one view model per history conversation until the sign-in changes, so they add up over a long
  session.

## Testing

- Replace the remaining fixed `Task.sleep` waits (about 170) and one- or two-second expectation bounds (about 110) in
  the unit tests with waits on the event under test. Hosted CI runners stall for seconds at a time, and the iOS job now
  fails on any failing or hung test instead of passing on a "0 failures" summary line.

- Build every `ChatViewModel` under test from test doubles. Its initializer defaults to `SettingsManager()`,
  `ChatDraftStore.shared`, the real memory, profile, audio and haptics use cases, and `AppleReminderScheduler`, so a
  test that omits an argument reads user settings or calls a system service. About 26 test files still build one that
  relies on at least one default; `ChatViewModelTests.makeIsolatedAgentViewModel` is the pattern to follow.

- Let `ScheduledTaskScheduler` start a scheduled turn once the chat catalog loads. It awaits `ChatViewModel.loadTask`,
  which also waits for the reminder tool's notification authorization read, so a slow notification service delays the
  run even though that read is meant not to hold up loading.

- Upload `TestResults.xcresult` from a failed iOS CI run so a test killed for hanging comes with its spindump. This adds
  an artifact upload action to the workflow.

## Skills

- An installed Skill Hub skill is a copy in `/v1/skills` and does not follow later versions of its Hub entry. Show when
  the Hub has a newer version and offer to replace the installed copy.
