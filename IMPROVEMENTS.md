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

- File a new agent chat into the folder that was on screen when New Chat was tapped, the way a model chat inherits
  its placement: the mirrored conversation's first save carries no creation placement, so an agent chat started
  inside a folder lands unfiled.

- Bound the Agents tab's reads by the chats a user actually has rather than by the agents listed. One
  `activeSessions(agentID:)` ask pages every session the caller holds with that agent, so many agents cost many asks
  on every beat even when few chats are open.

- Leave a failed or going-away kagent session out of what the Agents tab counts as running. The tab reads only
  `activeSessions(agentID:)`, which knows tasks and not session lifecycle, so an agent whose only unfinished task sits
  in a `failed` or `deleting` session shows a spinner and is counted on the Mac sidebar's Agents row, while that
  agent's chat list shows the session's lifecycle badge and no mark.

- Redact or remove the short undecodable SSE payload preview currently emitted by `ChatRepository` debug logging.

- Coalesce the Chats history's reloads of `.conversationDidUpdate`: a burst of agent chat writes in one run loop each
  reload the list and ask the server again. The Agents tab's reconcile already posts once for many bindings.

- Write the widget snapshot once per burst of conversation saves instead of after each one. An agent chat now saves
  its conversation when its session is created, at each turn's end, and after each transcript reload.

- Merge the messages of two conversations bound to one session before removing the shorter one, instead of keeping
  the longer one as it is.

- Resolve a Chats history row's bound session before its chat is built, so the history and the Agents tab can never
  hold two chats for one session in the moment before the binding is read.

- Keep a tool call's block id across a round trip through the local copy, so a chat that opens offline and sends
  before the server's transcript arrives does not write its seeded tool rows under new message ids.

- Queue the server's half of an agent chat's delete for when the server can be reached, and record a session-id
  tombstone the reconcile respects. Today the delete stops when `deleteSession(id:)` fails for any reason other than
  not-found, so an agent chat cannot be deleted offline, and a session that refuses the delete because of its
  lifecycle would come back as an empty row if the local delete went ahead.

- Drop a chat the Chats history opened once its view is gone and the Agents tab holds no chat for its session. The
  tab keeps one view model per history conversation until the sign-in changes, so they add up over a long session.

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
