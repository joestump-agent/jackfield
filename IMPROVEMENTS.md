# Improvements

This file tracks optional follow-up work that is not part of the current project contract. Specifications must describe
supported behavior and invariants, not pending improvements.

## Networking

- Give kagent stream requests the same cross-origin redirect refusal that `KagentHTTPClient` applies to unary calls;
  `URLSessionHTTPClient.stream` exposes no redirect delegate. An A2A turn's stream (agent chat) is therefore the one
  kagent request that may follow a redirect while it carries the bearer token.

- Refresh the kagent access token and retry a stream answered as unauthenticated, as `KagentAuthInterceptor` does for
  unary calls; today an expired token ends an agent chat turn with a sign-in notice.

## Chat Providers

- Put the LiteLLM chat and kagent behind one chat-provider interface: one chat screen and ViewModel whose backend is
  an adapter (LiteLLM chat completions, kagent A2A), with the toolbar and the composer offering what the provider
  supports. Today the providers share the transcript, its scrolling, and the composer field, but each keeps its own
  screen, ViewModel, and waiting row.

- Merge agent sessions into the chat history, so a row names the agent where a chat names its model. This needs the
  local-history model for kagent sessions that `kagent.instructions.md` leaves to a later decision: storage, sync,
  backups, and widgets.

- Give the transcript a provider-neutral message type, so a kagent message is no longer a `ChatMessage` built from a
  `KagentChatBlock` with its id hashed into a UUID.

## Kagent

- Confirm against the reference deployment that its Pocket ID client accepts `jackfield://kagent-oauth-callback` and
  which host serves the issuer when the issuer field is left empty.

- Confirm against the reference deployment whether an idle session reports `SUSPENDED`, and what a message sent to
  one does.

- Confirm against the reference deployment whether the gRPC A2A handler requires the `a2a-version: 1.0` header the
  client sends and whether it accepts a gzip-compressed request body; the client sends the header and never compresses.

- Confirm whether the reference deployment accepts the bearer token on every service, including the resource-writing
  ones, so that the app can warn rather than fail opaquely.

- Check that the kagent server answers before opening the sign-in window, so a mistyped server URL is reported before
  the user signs in at the provider rather than after.

- Resolve the principal again when sign-in kept a session without one: nothing asks `GetCurrentUser` after sign-in, so
  Settings shows "Unknown user" until the next sign-in.

- Reattach to a running turn with A2A `SubscribeToTask` after a dropped stream.

- Send a notification when a kagent turn finishes in the background, as the LiteLLM chat does, and back off between a
  chat's automatic catch-ups instead of stopping after `KagentChatViewModel.maximumAutomaticResumes`.

- Delete and rename a kagent chat from the agent's chat list with `SessionService` `DeleteSession` and an update of
  the session's name, as the Chats history deletes and renames a conversation.

- Show the parts of a turn the chat drops today: files (`raw` and URL parts) and the structured output of an agent
  with an output schema.

- Approve or reject the tool calls a kagent agent asks permission for, and open the URL a tool elicits, under the
  human-in-the-loop extension the chat already activates for `ask_user`. The chat reports both as unsupported today.

- Confirm against an agent whose model reports thinking that kagent marks those parts with `kagent.dev/a2a/thought`
  on the stream and in stored tasks; the reference deployment's agents sent none.

- Answer an agent that parks `input-required` or `auth-required` (questions and tool approvals) instead of telling the
  user to start a new chat.

- Have an agent's chat list read what is running from the Agents tab's answer instead of asking the server
  itself. The list reads `activeSessions(agentID:)` with its own list, so opening it asks again right after the tab's
  beat did, and a turn this device streams in the tab's chat counts for the list only once the server names it. The
  list reads the state only when it appears and on Refresh, so a mark can stay on screen until the list is refreshed.

- Bound the Agents tab's reads by the chats a user actually has rather than by the agents listed. One
  `activeSessions(agentID:)` ask pages every session the caller holds with that agent, so many agents cost many asks
  on every beat even when few chats are open.

- Leave a failed or going-away kagent session out of what the Agents tab counts as running. The tab reads only
  `activeSessions(agentID:)`, which knows tasks and not session lifecycle, so an agent whose only unfinished task sits
  in a `failed` or `deleting` session shows a spinner and is counted on the Mac sidebar's Agents row, while that
  agent's chat list shows the session's lifecycle badge and no mark.

- Redact or remove the short undecodable SSE payload preview currently emitted by `ChatRepository` debug logging.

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
