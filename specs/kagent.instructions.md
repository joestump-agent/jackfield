---
description: "Contract for the kagent backend: feature layout, OIDC sign-in, the gRPC-Web API, A2A streaming, and the agent chats Jackfield keeps as local conversations."
applyTo: "openclient-llm/Shared/Features/Kagent/**, openclient-llm/Shared/Core/Managers/SettingsManager+Kagent.swift"
---

# kagent

Jackfield talks to a user-configured [kagent](https://kagent.dev/docs/kagent/latest/) server as a second-class backend beside the LiteLLM server and the per-agent A2A card list. This spec
is the contract for that integration. Read it with `architecture.instructions.md`, `security.instructions.md`,
`concurrency.instructions.md`, and `testing.instructions.md`. Decisions that the MVP issues (#82 to #87) have not settled
yet stay in those issues; record each one here, not in the issue, in the change that settles it.

## Compatibility Target

- Target kagent 1.0 as deployed at `https://kagent.stump.rocks`, which runs behind Caddy with Pocket ID as the OpenID
  Connect provider. Treat that deployment as the reference for the wire contract.
- kagent 1.0 exposes a gRPC-Web API. Every call goes to `<base>/api/kagent.api.v1.<Service>/<Method>` under the
  configured base URL. Do not infer paths from the REST-shaped kagent console or from kagent versions other than 1.0.
- Protobuf contracts live in `proto/kagent/api/v1` (`common`, `system`, `agents`, `agent_templates`, `harnesses`,
  `sessions`, `models`, `tools`, and more) and `proto/a2a.proto` in `kagent-dev/kagent`. Read those files for request
  and response shapes; do not restate a message from memory.
- Generated code is pinned to the protos of the compatibility target. A server upgrade that changes a proto requires
  regenerating in the same change. Rely on protobuf's tolerance of unknown fields rather than hand-parsing.
- The identity page at `https://kagent.dev/docs/kagent/latest/operations/runtime/identity/` is the reference for how
  kagent resolves the caller.

## Feature Home And Target Ownership

- The feature lives in `openclient-llm/Shared/Features/Kagent/`. Create only the folders it needs: `Auth/`,
  `Generated/`, `Models/`, `Repositories/`, `Services/`, `UseCases/`, `ViewModels/`, and `Views/`. `Auth/` holds
  sign-in, token storage, the Connect interceptor that attaches the bearer token, and the HTTP client kagent calls
  go through. `Services/` holds the system monitors the feature listens to.
- `KagentAuthManager`, `KagentAPIClient`, and `KagentRepository` belong to this feature, not to `Core/`. Promote a piece
  to `Core/` only when a second feature owns it.
- Protobuf and Connect sources generated from the kagent protos are checked in under
  `openclient-llm/Shared/Features/Kagent/Generated/`. They have target membership in the `openclient-llm` and
  `openclient-llm-macOS` app targets only. `ShareExtension`, the widget extensions, and `WidgetsShared/` never compile
  them.
- Do not hand-edit generated files and do not add the repository header to them. Keep the generator's output as
  produced so that the folder can be regenerated deterministically. The pinned kagent commit, the generator versions, and
  the regeneration command are in `openclient-llm/Shared/Features/Kagent/README.md`.
- The approved dependencies are Connect-Swift and SwiftProtobuf. Do not add another gRPC, protobuf, or OpenID Connect
  library.

## Layering

The dependency direction follows `architecture.instructions.md`:

```text
View -> ViewModel -> UseCase -> KagentRepository -> KagentAPIClient -> Connect transport -> kagent
                                      |
                                      +--> KagentAuthManager (access token)
                                             \--> KeychainManager, SettingsManager
```

- `KagentAPIClient` owns the Connect configuration: the base URL, the gRPC-Web protocol for each service, call metadata,
  timeouts, cancellation, and the mapping of transport failures to one typed kagent error. It sends no request without
  a valid access token, which it obtains from `KagentAuthManager`. Unary calls time out after 30 seconds, on the
  client and in `grpc-timeout`. The A2A stream has no deadline, because Connect would cancel an open stream when it
  elapsed; its URL session gives up only after an hour without a byte, not URLSession's default minute, so a turn
  survives a slow tool call. Live clients share one `KagentHTTPClient`: a URL session per client would never be
  released. `KagentWholeBodyHTTPClient` sits under the Connect client and fails a unary answer whose body was cut
  short: Connect 1.2.3 trusts a frame's announced length without checking the body holds it and would trap.
- `ConnectKagentRepository` is the live `KagentRepository`. It follows `page.next_page_token` until it is empty,
  reads 100 sessions per page (kagent defaults to 50 and caps at 100), and asks for every agent in one call.
- `KagentAuthManager` owns the kagent-specific session state around a shared OpenID Connect AppAuth flow, plus token storage, refresh, and sign-out. It follows the shape of
  `MCPOAuthManager`: a `@MainActor` class that injects `SettingsManagerProtocol` and `KeychainManagerProtocol`, presents
  the authorization request through `AppAuth`, and shares one in-flight refresh so a rotating refresh token is used once.
  It is also the `KagentAccessTokenProvider` the transport obtains tokens from. It must not reuse the MCP per-server
  credential records or the `wtf.stump.jackfield:/oauth-callback` flow state.
- `KagentRepository` adapts generated message types to feature models. Outside `Generated/`, only `ConnectKagentRepository`,
  `KagentAPIClient`, and `KagentPrincipalResolver` name a generated type. Expose it through a protocol so UseCases and
  ViewModels can be tested with doubles, with one exception until #86: `KagentTurnStream` in `KagentRepository.swift`
  names `Lf_A2a_V1_StreamResponse`, so nothing above the repository handles that raw type and agent chat maps it to
  feature events.
- `SettingsManager` has a kagent extension (`SettingsManager+Kagent.swift`) for the non-sensitive `KagentServerConfiguration`
  (server URL, issuer URL, public client ID) and the discovered `KagentOAuthMetadata` endpoints, alongside the existing
  `SettingsManager+PersonalMCP.swift`. The access and refresh tokens, their expiry, and the origin they belong to form one
  `KagentCredentials` record behind `KeychainManagerProtocol` methods in the kagent namespace; they never go through
  `SettingsManager` values, logs, or `UserDefaults`.
- `KagentConnectClientFactory` builds the Connect client: gRPC-Web with host `<base>/api`, `KagentHTTPClient`, and
  `KagentAuthInterceptor`. `KagentAPIClient` (#84) builds on it rather than configuring Connect itself.

## Authentication

- kagent decodes the bearer token but does not verify it (`trusted-proxy`). The app must therefore obtain a real access
  token from Pocket ID, the provider in front of kagent. A self-signed or made-up token is a bug, not a shortcut.
- Sign in with OpenID Connect through the existing `appauth-ios` dependency using the authorization-code flow with
  PKCE and a public client. Request the scopes `openid profile email offline_access`. Discover the provider's endpoints
  from the issuer's OpenID Connect metadata rather than hardcoding them.
- The client is a static public client. Pocket ID has no dynamic client registration, so the user registers Jackfield once
  in Pocket ID and pastes the client ID into Settings; there is no client secret. `KagentClientRegistration` is the seam
  that supplies the ID, so a registered client can be introduced without touching sign-in.
- The issuer is a Settings field with no default. When it is empty the server's origin is the issuer, which is where
  Pocket ID serves its metadata when it fronts the kagent host itself. A browser redirect to a sign-in page is therefore
  never parsed; the app always starts from the issuer's discovery document.
- OpenID Connect Discovery requires the document's `issuer` to be identical to the issuer it was fetched for, so
  `KagentOIDCDiscovery` compares the two and rejects a document whose `issuer` differs. The comparison tolerates only
  differences that carry no meaning in a URI: scheme and host case (RFC 3986 section 6.2.1), an explicit default port
  (`:443` for https, `:80` for http), and one trailing slash. Path case, query, fragment, user info, a non-default
  port, and more than one trailing slash stay significant; a query or fragment is forbidden in an issuer identifier
  and never matches. A mismatched document may name another party's endpoints, so discovery fails the sign-in with
  `KagentAuthError.issuerMismatch` rather than adopting them. When no candidate location serves a usable document at
  all, discovery fails with `discoveryFailed` instead.
- The redirect URI is `jackfield://kagent-oauth-callback`, distinct from the MCP callback
  `wtf.stump.jackfield:/oauth-callback`. Both apps already register the `jackfield` scheme, so no entitlement or
  URL-type change is needed: `URLSchemeParser` turns the host into
  `URLSchemeAction.kagentOAuthCallback`, and `URLSchemeManager.receive` hands the URL to
  `KagentAuthManager.shared.handleCallbackURL` as the app receives it, without waiting for `HomeViewModel` to be on
  screen. The manager matches the `state` parameter to the pending AppAuth session and ignores any other callback.
  A matching callback that AppAuth refuses ends that flow as a failed sign-in instead of leaving it pending, so
  Settings never waits on a sign-in that can no longer complete.
  AppAuth 3.1.0 keeps no flow state on disk, so a sign-in interrupted by the app being terminated starts over on the
  next attempt; only a completed session is restored on a cold start.
- While a sign-in is working, the kagent Settings section shows a Cancel control. Tapping it fails the pending AppAuth
  flow with `userCanceledAuthorizationFlow` and resumes the sign-in task as `signInCancelled`, so the section returns to
  the signed-out state with no error. This is the way back when a sign-in is abandoned in the browser: on macOS, closing
  the browser window reports nothing through the session, so without Cancel the section would stay stuck showing a
  sign-in in progress. `KagentSettingsViewModel.cancel` drives it; cancelling an idle section is a no-op. Before
  the browser opens, while the sign-in provider's configuration is still loading, there is no flow to fail: Cancel
  stops the sign-in task instead, and the request's own cancellation error is not shown.
- Store the session as one `KagentCredentials` Keychain item with device-only accessibility (`AfterFirstUnlockThisDeviceOnly`).
  `deleteAll()` and Reset App Data must remove it, and the manager drops its in-memory account when `.appDataDidReset` is
  posted.
- Reset App Data ends any kagent sign-in under way as cancelled, not failed, so Settings returns to the signed-out state
  with no error. A sign-in waiting in the browser has its pending AppAuth flow failed with `programCanceledAuthorizationFlow`
  rather than `userCanceledAuthorizationFlow` and its continuation resumed as `signInCancelled`: the sessions tell the two
  apart, while callers treat both as a sign-in to abandon silently. Before the browser opens, and while the server confirms
  the user after it answered, the sign-in notices the reset at its next step, does not open the browser or rebuild the
  session, and ends as `signInCancelled` too. A sign-in that completes after the reset owns the session: the answer of a
  sign-in still waiting when it completed is written to nothing.
- Refresh proactively before expiry and on one rejected access token. An offline device keeps its credentials; only an
  explicit rejection by the provider invalidates the grant and returns the user to the signed-out state.
- Bind credentials to the origin they were issued for. Changing the kagent server URL to another scheme, host, or port
  signs the user out, and `validAccessToken(for:)` refuses and discards a token whose origin differs from the configured
  server. A change that keeps the origin, such as a path change, keeps the session.
- A token is requested for a named origin. A client outlives a change of the configured server, so
  `validAccessToken(for:)` and `accessToken(replacing:for:)` also refuse a caller whose origin is not the session's,
  without refreshing and without ending the session: a client built for the previous server never receives the token
  of the new one.
- Requests carrying the token do not follow cross-origin redirects: `KagentHTTPClient` refuses them for unary calls.
  Streams use the session's default redirect behaviour, so a stream is the only kagent request that may follow a
  redirect.
- `KagentAuthInterceptor` adds `authorization: Bearer <token>` metadata to unary calls and streams whose URL has the
  origin its client was built for, asks for the token by that origin, and refuses any other request without a token. A
  unary call answered as unauthenticated is refreshed once, through `accessToken(replacing:for:)`, and sent again; the
  second answer is final and streams are not retried. When the interceptor refuses a call, for example because the user
  is signed out, Connect completes it with `code == .ok` and the `ConnectError` in `ResponseMessage.result`, so callers
  must inspect `result`.
  That error is `unauthenticated` only when the user is signed out; any other refusal, such as an offline refresh,
  is `unavailable`, because the stored session is still valid.
- A unary call that fails before any HTTP status, such as an unknown host or a refused or timed-out connection, is
  answered by `KagentHTTPClient` as `unavailable` with a `ConnectError` whose `exception` is the `URLError`. Connect
  hands on a `ConnectError` it is given and replaces any other error, so that cause is how a caller tells a server
  that was never reached from one that answered with a failure. `KagentError` maps both to `unavailable`.
- Sign-in stores the session before it resolves the principal, and keeps it when the server answers but cannot confirm
  the user yet (`principalUnavailable`). Sign-in signs the session out again when the server answers the newly issued
  token as unauthenticated, and when no answer comes back from the server URL at all (`serverUnreachable`), so
  Settings never shows a user as signed in to an address that has not answered. The message for an unreachable server
  tells the user to check the server URL and their connection.
- Sign-out revokes the refresh token at the provider's revocation endpoint when discovery published one, best effort,
  then removes the tokens, the expiry, the discovered endpoints, and any in-memory account state.

## Wire Contract

- Build each call as `<base>/api/kagent.api.v1.<Service>/<Method>` with the access token as `authorization: Bearer
  <token>` call metadata. The token travels as metadata, never as a query parameter or a header added outside
  `KagentAPIClient`.
- Normalize the configured base URL once: trim whitespace, require an `http` or `https` scheme and a host, and remove a
  trailing slash or a pasted `/api` suffix before appending `/api/`. Reject a URL that carries a user name or password,
  and keep the path percent-encoded while rebuilding it.
- Services in scope for the MVP, with the purpose of each:

| Service | Used for |
|---|---|
| `kagent.api.v1.SystemService` | `GetCurrentUser`: resolve the signed-in principal and verify the configuration. |
| `kagent.api.v1.AgentService` | `ListAgents`, `GetAgent`, and `CreateAgent` for the create-an-agent form. |
| `kagent.api.v1.SessionService` | `CreateSession`, `ListSessions`, `GetSession`, and `DeleteSession`: the conversations the principal has with an agent. |
| `A2AService` (`proto/a2a.proto`, package `lf.a2a.v1`) | `SendStreamingMessage` for a turn, `CancelTask` to stop it, and `SubscribeToTask` to reattach to a running or finished one. `GetTask` is not called: what a chat wants to know of a task, whether its status moved past what its stream said, `ListTasks` narrowed by `status_timestamp_after` answers for the whole session at once. |

- `AgentTemplateService`, `HarnessService`, `ModelService`, `ToolService`, and `EgressPolicyService` are not written by the
  MVP. Read-only calls that a form needs, such as `ModelService` for the model picker, are in scope only when the form
  cannot work without them.
- Out of scope until a later issue: teams and multi-agent orchestration, human-in-the-loop tool approvals and URL
  elicitation, scheduled runs, session shares, sandboxes, and checkpoints. Answering an agent's `ask_user` questions
  is in scope; see Streaming Turns.
- The RPCs in use, from the protos of the compatibility target:

| Repository call | RPC | Request |
|---|---|---|
| `currentUser()` | `kagent.api.v1.SystemService/GetCurrentUser` | Empty; the answer carries the token's claims. |
| `listAgents(namespace:)` | `kagent.api.v1.AgentService/ListAgents` | `namespace`, optional; no limit asks for every agent. |
| `getAgent(id:)` | `kagent.api.v1.AgentService/GetAgent` | `ref` with the agent's namespace and name. |
| `listSessions(agentID:)` | `kagent.api.v1.SessionService/ListSessions` | Optional `agent` reference; the caller's sessions only. |
| `getSession(id:)` | `kagent.api.v1.SessionService/GetSession` | `session_id`, a UUID. |
| `deleteSession(id:)` | `kagent.api.v1.SessionService/DeleteSession` | `session_id` and `force: true`. |
| `createSession(agentID:name:)` | `kagent.api.v1.SessionService/CreateSession` | `agent`, a fresh `request_id` as the idempotency key, and `name`. |
| `streamTurn(sessionID:agentID:text:messageID:)` | `lf.a2a.v1.A2AService/SendStreamingMessage` | `tenant` is the agent's `namespace/name`; the message's `context_id` is the session ID, and its `message_id` an id the chat chose. A session that cannot take the message yet refuses it retryably; see Streaming Turns. |
| `answerQuestion(sessionID:agentID:request:answers:)` | `lf.a2a.v1.A2AService/SendStreamingMessage` | As `streamTurn`, with the message's `task_id` the task that waits, the answer in its metadata, and a message id the repository names. |
| `subscribeToTurn(sessionID:agentID:taskID:)` | `lf.a2a.v1.A2AService/SubscribeToTask` | `tenant`, and `id` is the A2A task whose run is still going. |
| `cancelTurn(sessionID:agentID:taskID:)` | `lf.a2a.v1.A2AService/CancelTask` | `tenant`, and `id` is the A2A task the turn runs as. |
| `loadTranscript(sessionID:agentID:)` | `lf.a2a.v1.A2AService/ListTasks` | `tenant`, `context_id` is the session ID, `page_size` 100, `include_artifacts` true; every page is followed. |
| `latestTaskStatus(sessionID:agentID:after:)` | `lf.a2a.v1.A2AService/ListTasks` | The same narrowing with `status_timestamp_after` set to `after` and `include_artifacts` false; every page is followed. It answers with the newest status timestamp it found, or nothing when no task changed since. A returning chat and the watch of a stream gone quiet both make this their one cheap ask. |
| `activeSessions(agentID:)` | `lf.a2a.v1.A2AService/ListTasks` | `tenant` with no `context_id`, which asks across every session of the agent; the `status` filter takes one state, so this is one paged ask per unfinished state — `submitted`, `working`, `input_required` — with `page_size` 100, `include_artifacts` false, and `history_length` 0. Every page of every state is followed, and a task's `context_id` is what maps it back to the session recents lists. Each session is reported once: when it holds a run and a question both unfinished, the run going on is kept. |

- An agent is identified everywhere by `namespace/name`. Its `Agent` message holds a custom resource as a
  `google.protobuf.Struct` and has no description or model of its own: both live on its template and are readable only
  when the template is inline. `KagentAgentSummary` therefore reports them as absent for an agent that references a
  shared template.
- A session's title is its `name`, empty when unnamed. `SessionService` carries no transcript: the messages of a
  session are read with A2A `ListTasks` for its context, which agent chat (#86) adds.
- `streamTurn`, `answerQuestion`, and `subscribeToTurn` return a `KagentTurnStream` whose `events` are
  `KagentTurnEvent`s, mapped frame by frame by `KagentTurnEventMapper` inside the repository so no generated type
  leaves it. `KagentTurnStream.cancel()` only closes the client stream; `cancelTurn` is what stops the run.
- Every message a turn or an answer is sent as names the A2UI A2A extension,
  `https://a2ui.org/a2a-extension/a2ui/v1.0`, in `message.extensions`, and carries the renderer's capabilities in
  `message.metadata["a2uiRendererCapabilities"]`: `{"1.0": {"supportedCatalogIds": [...]}}`, the catalogs of
  `JackfieldCatalog.catalogIDs` (the Basic Catalog and Jackfield's own, for 1.0). Jackfield always renders A2UI, so
  every message advertises it; an agent reads a message without the entry as a turn that offers no A2UI. An answer
  to a question carries it beside the human-in-the-loop extension's key in the same metadata. The capabilities are
  written by `KagentTurnEventMapper.a2uiRendererMetadata` rather than through the main-actor surface store, and a
  test holds the two to the same value. No `a2uiRendererDataModel` is sent: no surface enables Data Model Sync.
- Every A2A call sends `a2a-version: 1.0` and `a2a-extensions`, which names the extensions the client reads, joined
  with `, `: `https://kagent.dev/extensions/hitl/v1` and `https://kagent.dev/extensions/usage/v1`. A turn sent
  without the first parks on a question with no request the client can answer. `SubscribeToTask` sends
  `a2a-version` alone.
- An interceptor-refused call is not an HTTP answer: check `ResponseMessage.result`, never `code` alone.
- Map transport status codes to the typed kagent error before anything reaches a ViewModel: unauthenticated and
  permission-denied mean sign in again, not found and failed-precondition are per-resource, unavailable and deadline
  exceeded are retryable. User-facing messages are localized and never include server payloads.
- `KagentError` is that mapping. A status kagent sends in trailers maps by its meaning: unauthenticated, permission
  denied, not found, failed precondition, unavailable, and deadline exceeded keep their case, canceled becomes
  `cancelled`, and every other code is `unknown(code:)`. An HTTP status from a proxy follows Connect's own mapping,
  so an HTTP 404 is `unimplemented`, not a missing item. A refused interceptor is `invalidConfiguration(.signedOut)`,
  an answer Connect cannot read is `invalidResponse`, and an empty or malformed server URL is
  `invalidConfiguration(.missingServerURL)` or `.invalidServerURL`. Only `unavailable`, `deadlineExceeded`, and
  `sendNotAccepted` are retryable.
- A failed precondition on a streamed send reads its details first. a2a-go attaches a
  `google.rpc.ErrorInfo` to every A2A error, in the a2a domain; kagent refuses a session that is still
  dispatching, or held by a lifecycle operation, with that status, and the busy refusal names
  `KAGENT_SEND_NOT_ACCEPTED` and `retryAfterMs` in the detail's metadata. Such a refusal maps to
  `sendNotAccepted(retryAfter:)`, whose message is the app's own: the details are the server's and
  are never logged or shown. `KagentErrorInfo` is that detail's schema, written by hand because the
  generated set covers the kagent protos only. Every other call maps the same status as plain
  `failedPrecondition`: on `CancelTask` it means the run already ended.

## Streaming Turns

- kagent refuses a message sent while its session's previous input is still being dispatched or
  settled, and one sent to a session that is not ready or is held by a lifecycle operation, both as
  the retryable `sendNotAccepted`. A refused send is tried again under the same `message_id`, beside
  the same user row: the first wait is the one the refusal asked for, or the base pause when it
  asked for none, each later wait at least as long again, none longer than
  `KagentChatViewModel.maximumSendRetryDelay`, until the waits together pass
  `KagentChatViewModel.maximumSendRetryWindow`. A retry with the same id is safe because kagent
  accepts a message that opens a task once. A send that never lands gives up its row, returns the
  message to the composer exactly as the user typed it, and says why in a notice; the turn ends
  idle. A stop that comes during a retry wait ends the turn as any stopped send does. A refusal of
  a turn that is not a draft send, an answer among them, is reported as a failure without retry.
- A turn is one A2A request for a session that returns incremental updates. Cancel stops the stream and the server-side
  run through the cancellation call that A2A defines for it; closing the socket alone is not a cancel, because the
  gateway keeps a disconnected run going. Stop therefore closes the stream at once, tells the server through
  `CancelTask` with the task id a frame named, and reports when that call failed because the run may still be going;
  not-found and failed-precondition mean the run had already ended and are not reported. A turn stopped before any
  frame named its task can only close the stream. A turn the user stopped ends as stopped, whatever the call it
  cancelled threw, and a stop that loses the race with a session being created sends no message.
- `cancelTurn` returns the state `CancelTask` left the task in. kagent answers a task that had already finished with
  the state it finished in rather than an error, so `completed` means the stop came too late: the server holds the
  whole reply and the closed stream left only its beginning. The chat then reloads the session's transcript in place
  of the cut-off text and its stopped notice, unless the transcript has moved on from that turn. A task the server
  did cancel is stored without its partial reply, so the chat keeps what arrived and reloads nothing.
- `deleteSession(id:)` always sends `force`, so the server ends the turns still going in a session instead of
  refusing the deletion while one is active: deleting a chat is how a run that got away is got rid of. A session the
  server answers as not found was already gone, which counts as deleted.
- Only Stop sends `CancelTask`. New Chat, opening another session, sign-out, and a chat view model going away close
  the turn's stream and leave its run going on the server, where reopening the session finds it.
- A turn's tasks act only on the transcript that started them. New Chat, opening another session, and sign-out end the
  turn here and advance a generation; the turn's late end, its late stop failure, and frames still buffered are checked
  against it and dropped. Only the text row being written streams: another row starting, and the turn ending, end it.

### Leaving And Returning

- `KagentOpenChatsViewModel` is owned by `HomeView`, so it outlives every view that shows an agent chat. It keeps one
  `KagentChatViewModel` per agent conversation, by the conversation's id, for as long as the kagent session lasts:
  choosing another chat, starting a new chat, or closing the drawer leaves the previous chat and its turn as they are,
  and returning to it from recents shows the same chat. A chat is also kept by its A2A context id, the session's id:
  a conversation bound to a session whose chat is already open opens that chat, and a chat that moves to another
  conversation of its session, as New Chat in place does, is kept under the one it is on. It loads no agents list and
  polls nothing. The open chats are restated in A2A terms in `a2a.instructions.md`; the move of this owner onto the
  A2A engine follows #191.
- When the kagent sign-in changes, `HomeView` sends `sessionChanged`, which signs every open chat out, closing its
  stream, drops the chats with the session they belonged to and the sessions their bindings named, cancels a
  reconciliation still in flight, and discards the repository built for that server. `HomeView` also forwards the
  scene becoming active or entering the background to every open chat, on screen or not.
- `viewAppeared`, sent when the root comes up, and `sessionChanged` reconcile the server's sessions into local
  conversations, as Relationship To Local Conversations describes.
- At most three chats stream at once across the app (`KagentOpenChatsViewModel.maximumStreamingChats`). When a fourth
  begins, the oldest stream is closed without stopping its run: what it delivered is written into the local
  conversation, the closed chat reads the session's transcript the next time it is in front, and reopening its session
  from recents attaches to the task again, the way a scene returning from the background does. A chat whose turn
  already ended is not counted.
- Which sessions are running or waiting for an answer is what `activeSessions(agentID:)` answers. Nothing reads it on a
  beat: recents reads it when the list loads and reloads (`ConversationListViewModel.reloadAgentChatsState`), and only
  for the agents the history holds chats with. A read that fails leaves the answer it had, so a run is not reported
  stopped only because the server did not answer. Agents are asked one at a time, because one ask pages through every
  session the caller holds with an agent. `KagentTurnState` is the one model of what a task's state means, and
  `KagentActiveSession` reports a session by it, with the ids of every unfinished task the session holds, since a stop
  cancels tasks by id.
- A recents row reads `KagentOpenChatsViewModel.activity(agentID:session:)` before the server's answer: `nil` when no
  open chat holds that session, and otherwise what that chat shows, so a turn this device streams reads as running, and
  one parked on a question reads as waiting, both before any read of the server can name them. A row offers no Stop; the
  chat streaming the turn is what cancels it.
- A turn whose stream ends while its run may still be going, because the server named its task but never said how it
  ended (the stream failed, or closed before a terminal state) and neither Stop nor a refused session ended it, is
  caught up rather than reported. While the app is in the foreground the chat reloads the session's transcript at
  once; in the background it waits until the scene is active or the chat appears again. A turn that failed before any
  frame named its task is caught up the same way once the chat knows its session, because the server may have taken
  the message without ever saying so: the chat chooses the `message_id` it sends under, shows its own row under that
  id, and looks for it in the transcript it reloads. A session that holds it shows the turn, and a last task still
  running in it is attached to. Only a session that does not hold the message keeps a notice, because the server
  never took the message; the rows the chat holds, the user's among them, stay so it can be sent again. kagent
  accepts a message that opens a task once per session, so the id the chat chose names one turn however often the
  same message is sent; a reload is what looks for the turn, not a resend.
- A scene that comes back from the background re-attaches an active turn the server named, rather than trusting the
  stream it kept, which may have died without an error while the app was away: the chat closes the stream without
  stopping the run and attaches to the task again, and the snapshot rebuilds the reply. A scene that only passed
  through inactive, as Control Center and the app switcher make it, keeps the stream, and so does a turn being
  stopped or one whose task the server has not named yet.
- A turn streaming in the foreground is watched for silence, because kagent sends no heartbeat and the stream's own
  idle timeout is an hour: a connection dropped without an error, by a proxy's idle timeout or a NAT rebinding, is
  otherwise waited out for that hour while the agent goes on working. Once `KagentChatViewModel.streamSilenceInterval`
  (about a minute) passes with no event arriving, one `latestTaskStatus` ask checks the session for a task status newer
  than the newest one this stream's frames carried, falling back to the chat's wider watermark while no frame said one.
  An answer newer than that means the stream missed it, the run moving on or ending or parking alike: the chat closes
  the stream without stopping the run and attaches to the task again, the snapshot rebuilds the reply, and the
  watermark moves so the next ask looks only for what is newer still. A stream whose task has not moved on, a long
  tool call among them, keeps its connection; an answer no newer than the watermark is not missed progress; a failed
  ask says nothing and the next beat tries again. Events arriving reset the beat, and a watch stops when the turn
  ends, its stream closes, or the scene leaves the foreground; what a backgrounded chat missed belongs to the return,
  and a stream that died before any frame named its task is still caught up through the message the chat sent.
- The scene's phase moves neither for a Mac's sleep and wake nor for a network handoff, on any platform, so a chat can
  go on waiting for a stream whose connection the system threw away, for the stream's whole idle hour.
  `KagentOpenChatsViewModel` therefore watches a `KagentConnectivityMonitoring` beside its chats (live:
  `KagentConnectivityManager`, which is `NWPathMonitor` on every platform and, on macOS,
  `NSWorkspace.didWakeNotification` on top), and hands each event to every open chat as `connectionMayHaveDropped`,
  on screen or not. A chat in front catches up exactly the way it does on return from the background, re-attaching an
  active turn and checking an idle one's session; a chat the scene left behind asks nothing, since its next scene in
  front runs the same catch-up. The monitor publishes a change only once the system has been quiet for a short window,
  so one wake and the path changes it causes, or a handoff that reports itself several times, are a single catch-up.
- A chat whose transcript is loaded and whose turn is idle checks the session when it comes back in front, whether
  the chat appeared again or the app left the background: one `latestTaskStatus` ask for what is newer than the
  newest task status timestamp the chat has seen, which its last load and the frames of its turns keep current. A
  session that changed is read again, which attaches to a last turn whose run is still going; one that did not
  change keeps its rows. A check that fails says nothing and waits for the next time the chat is in front, and a
  turn streaming here is never refreshed over. A session with no readable status timestamps yet is asked for
  everything, which is what makes a first turn sent from elsewhere findable.
- Loading a transcript whose last task is still submitted or working attaches to it with `subscribeToTurn`, whether
  the load caught up with a dropped stream or reopened a session from recents. The stored reply stays on screen until
  the subscription's first frame, a snapshot of the task, which replaces the rows after the last user message, so the
  reply is shown once under the stream's ids. A subscription refused or dropped before that frame keeps the stored
  reply. A turn attached to again is a turn like any other: Stop cancels it and its end is reported the same way.
- A catch-up whose load fails keeps the rows on screen, adds the failure as a notice, and tries again when the chat is
  next in front. The chat starts at most `KagentChatViewModel.maximumAutomaticResumes` catch-ups on its own; then it
  reports how the turn ended and waits for the user to come back to the chat or the app, which resets the count.
- On iOS a turn holds `StreamingBackgroundUseCase` from its start to its end, reporting thinking, responding, and tool
  use, so the stream can go on for a while in the background. When that time expires the chat closes the stream
  without stopping the run and catches up once it is in front again.
- These server-streaming RPCs are covered by Connect-Swift's generator with `ServerOnlyAsyncStreamInterface` over
  gRPC-Web, so no dedicated `URLSession` streaming client is needed at the `KagentAPIClient` boundary.
- Surface token deltas as they arrive, keep partial output when a stream fails, and make resume reload the session's
  events instead of replaying the user's last message.
- A `StreamResponse` maps as follows. A status update or task frame yields the task id once, then its state, and a
  status that carries a timestamp says it once per time as `statusTimestamp`; a terminal
  or waiting state ends the turn once, and later frames of the same stream only complete content. A stream that ends
  cleanly before such a state ends the turn as interrupted, keeping what arrived. A frame the stream fails with maps
  to `KagentError` through `KagentError(streamCode:error:)`.
- Text arrives per artifact. The first text of an artifact, and any frame that does not set `append`, replaces the block
  under the artifact's id; a frame with `append` appends to it, which is how the runtime streams tokens. A status
  message's agent text is a block under its message id, and an artifact whose whole text repeats it takes over that
  block so the reply is shown once. The user message a status echoes is not shown.
- A data part whose `kagent.dev/a2a/part-type` metadata is `function_call` or `function_response` is a
  `KagentToolActivity`, bounded to 32 KiB of JSON per argument or response. The chat pairs a result with the call that
  shares its call id, or its name when the agent gave none. A task snapshot delivers a tool part only when the stream
  has not already delivered it, and the chat takes a call or a result it already shows as that row again, because
  the snapshot of a resumed turn repeats the calls made before it parked. A call carries the
  `kagent.dev/a2a/usage` of its artifact, which is the model response that made it; a result carries none. Raw, URL,
  structured-output, and any other data part is not shown and is left to an extension plugin; none is claimed yet.
- A data part whose `metadata["mimeType"]` is `application/a2ui+json` is the A2UI A2A extension
  (`https://a2ui.org/a2a-extension/a2ui/v1.0`). Its `data` is a list of A2UI messages, up to 256 per part and
  1 MiB of JSON each, each carried as JSON with sorted object keys so the same message is the same bytes; a
  message that is not an object is dropped and the rest of the part still applies. Such a part maps to an
  `a2ui(KagentA2UIBatch)` event under the id `<artifact id>/a2ui/<part index>`, beside the artifact's text and
  tools, and a stored artifact holds the same batch among its transcript entries. A task snapshot does not deliver
  a batch again; the same part index rewritten with other messages is a new delivery. The chat folds every batch,
  in order, into the `A2UISurfaceStore` it keeps for its transcript, and shows one `a2ui` row for each batch that
  holds a `createSurface`, which renders the surfaces it created from the store; a batch that only changes
  existing surfaces adds no row. A transcript that is loaded or discarded rebuilds the store from its first batch,
  and a surface is never mirrored into the local conversation.
- A surface row is where its data part arrived, in the order of the turn's other rows, and `KagentA2UISurfaceView`
  renders each of its surfaces with the SDK's `Surface` and Jackfield's component catalog, as the A2UI Samples page
  does. `createSurface`, `updateComponents`, `updateDataModel`, and `deleteSurface` apply in arrival order, each
  message through the store. A batch that updates existing surfaces changes no row: the surface it changes is the
  same object the row already shows, so the row keeps its identity and the transcript does not scroll or lay out
  anew, which is what keeps the reader's place and the text they typed into the surface. A `deleteSurface` takes the
  surface out of the row that showed it and the row out of the transcript once it shows none; the store forgets the
  surface with it.
- A message the store cannot decode, or a surface a batch says it creates that the store does not hold
  afterwards, is reported and never crashes the chat: the batch's other messages still apply, and one
  `surfaceUnreadable` notice follows where the batch arrived. Its text is the app's own and names no server
  payload. A message aimed at a surface the transcript never made says nothing, as there is nothing to show for it.
  A batch whose `createSurface` did not apply adds no row, since the store holds nothing for the row to show. A
  snapshot that delivers a batch again under the same id and the same messages applies nothing: a second
  `createSurface` for a surface the store holds would only be refused.
- The chat keeps every batch it fed the store, with the turn each arrived in. A transcript load, New Chat, opening
  another session, and sign-out empty both. A turn attached to again drops the reply of the last turn on the
  subscription's first frame, and with it what that reply's batches did to the store: the surfaces of the turns that
  stay are rebuilt from their batches, in order, so the snapshot builds the reply's changes on the surface as the
  turn before it left it.
- A call whose turn ended before a result arrived is not running. The chat marks such calls when a turn ends, unless
  it parked on a question the chat can answer, and when it reads a transcript, except in the turn that still waits
  for an answer. The row then reads as skipped, with a fixed English result in the regular chat's skipped form, and
  no later call or result is paired with it.
- A text part whose `kagent.dev/a2a/thought` metadata is true is the model's thinking, not its reply. The mapper
  leaves it out of the artifact's text and emits it as `thoughtReplaced` and `thoughtAppended` under the id
  `<artifact id>/thought`, replaced and appended as the artifact's text is.
- The chat shows a turn as the regular chat shows an agent run, with the same views. The tool calls of one artifact
  are one `AgentRoundCardView`, numbered from one within the turn a user message starts, with the thinking that came
  before them and the usage of their model response; thinking before a reply is that message's thinking row, and
  thinking nothing followed yet is a row of its own. Activity rows sit `AgentActivityLayout.rowSpacing` apart, and
  the Show Agent Debug Details setting applies as it does there. `KagentChatFeed` does this grouping from the
  transcript's rows, as a pure function, and `KagentChatFeed.transcriptItems` adapts the result onto the shared
  `ChatTranscriptItem`s, so the layout and the spacing are the chat's (`chat-visual-style.instructions.md`). A kagent tool has no title or description to show: its name is shown
  verbatim in the monospaced style, except `ask_user`, which reads as the regular chat's Ask User tool.
- A harness writes some tag-shaped blocks into a reply for the model rather than the reader. The chat recognizes only
  the tags it names, through `KagentHarnessMarker`: a complete `<tag …>…</tag>` block whose opening tag starts a line
  outside a fenced code block. Any other tag, a tag in running prose or code, and a block whose end has not arrived are
  the agent's own text and stay visible. An agent text row with a `compaction_info` block, which a Crush harness
  writes after the summary that replaces earlier messages when it compacts its context, is a
  `KagentChatCheckpoint`: `KagentChatFeed` shows it as one collapsed activity-style row titled with the block's
  `replaced_messages` count when it is a positive number, and expanding the row shows the rest of the reply as the
  agent's message, with its thinking, time, and usage. The block's attributes other than the count, its path, and its
  prose are never shown.
- kagent reports token usage in A2A metadata, and the mapper emits `usageReported` when a frame carries a count. The
  `https://kagent.dev/extensions/usage/v1` entry (`inputTokens`, `outputTokens`, `totalTokens`) counts the whole task:
  kagent puts it on the status update that ends an execution and on the task, and the latest one replaces any
  earlier. The per-event `kagent.dev/a2a/usage` entry (`promptTokenCount`, `candidatesTokenCount`, `totalTokenCount`)
  on a status or artifact update, or on an artifact, counts one model response, and stands in until the task's count
  arrives, never after. A count of nothing, a negative one, and a value that is not a number are absent. The chat
  puts the turn's usage on the last text row of the turn, under the Show Token Usage setting. The task's own count
  also shows a rate: its generation time is the span from the task's `kagent.dev/a2a/task-created-at` to the time of
  the status that carries the count, in a stream or on a stored task. kagent states no generation time, so that span,
  which also holds the turn's waiting and tool runs, stands in and understates the rate. Without either time, or when
  the end does not follow the start, the count shows no rate; a model call's count never shows one.
- A stored message is dated by its `kagent.dev/a2a/timeline-position` metadata, an RFC 3339 time. Without one, a user
  message takes the task's `kagent.dev/a2a/task-created-at` and a reply takes the task's status timestamp; a user
  message with none of them is dated when it is read, and a reply when it is first shown, as the rows of a live turn
  are.
- The transcript sits in the shared `ChatTranscriptScrollView` and follows the chat's Scroll Follow rules, with its
  buttons back to either end and the date of what is in view while the reader scrolls.
  `KagentChatViewModel.scrollSnapshot` drives it: the session names the transcript, so New Chat and a reopened session
  start at the transcript's end; each user message starts a response; and every change to the rows is streamed
  content. A turn caught up after its stream dropped starts no response, so it leaves a reader who scrolled away where
  they are.
- The session is created on the first message and titled with its first line, cut to 60 characters. kagent refuses
  a name that starts or ends with a separator or holds a control character, so control characters become spaces and
  the name is trimmed again after the cut, which can end on the space between two words.
- An agent is reached from the chat's target picker and from the chats it has in recents; there is no agents list and no
  per-agent session list. Choosing an agent in the target picker starts a new chat with it, and New Chat opens an empty
  chat with the last target used, an agent when the last chat was with one. An agent chat is a row of recents like any
  chat, and the row carries a badge when the session is not ready (see Session Lifecycle), and a mark when the agent is
  still working in the chat or is waiting there for the user: a spinner while it runs, which under Reduce Motion is the
  word Running, since the spinner is the one animation that setting does not stop, and Waiting for you when it has
  stopped for an answer. A task in a state this build does not know shows nothing.
  `KagentSessionSummary.activityMark(for:)` settles what the row draws.
- A row in recents reopens its conversation, whose transcript is read with `loadTranscript`, which sends nothing.
  A session the chat just created counts as loaded, so a load never lands over its turn; Send waits for a load in
  flight; a failed load offers Retry, and one refused as unauthenticated says so in the emptied transcript.
  A stored task yields its user messages, its artifacts, and how it ended when it did not complete, or `turnRunning`
  when it is still submitted or working, with the turn's usage on the last text of its reply. The task's other
  history is not shown: an agent message there is a question the `ask_user` call already shows. kagent returns the
  user's messages and the artifacts as two lists, so when every one of them has a timeline position they are shown
  in that order, which puts an answer between the call that asked and the reply that followed; otherwise the user's
  messages come first.
- An agent asks the user with kagent's `ask_user` tool, under the human-in-the-loop extension
  `https://kagent.dev/extensions/hitl/v1`. The turn then ends `input-required`, and its status message lists the
  extension and carries, under the extension's URI in its metadata, `type` `ask_user_request`, an `id`, and
  `questions`, each with a `question`, optional `choices`, and `multiple`. `KagentTurnEventMapper.questionRequest`
  reads it into a `KagentQuestionRequest` and the mapper emits `questionAsked` before the turn ends. The status
  message's text only repeats the questions and is not shown, and the pending result `ask_user` reports while it
  waits is not a result, so the call's row stays active.
- A request is read only when the state is `input-required`, the message lists the extension, the type is
  `ask_user_request`, the id is not empty and at most 256 bytes, and it holds one to ten questions that each have
  text. A question shows at most 2,000 characters and 20 text choices of 200 characters. Any other request, a tool
  approval or a URL elicitation among them, is not a question.
- The questions of one request are asked one at a time in `UserQuestionView`, the sheet the regular chat asks with,
  and answered together, because kagent pairs answers with questions by position. A question with `multiple` lets
  several choices be picked, and every question takes a typed answer, as kagent accepts any text. A skipped question
  still takes its place, with a fixed English sentence that tells the agent to use its best guess.
- `answerQuestion` sends a user message to the task that waits: its `task_id`, the extension in `extensions`, and
  under the extension's URI in its metadata `type` `ask_user_response`, the request's `id`, and `answers` with one
  `answer` list per question. Its text is the answers, one line per question, which the transcript shows as the
  user's message. It refuses an answer that does not cover every question. The stream it returns is the resumed
  turn, handled as any turn.
- A live turn that asks presents the question once its stream has ended. A session read back that ends on a
  question shows that the agent is waiting and an Answer button, and asks nothing unprompted; a question the
  conversation went past is a notice and cannot be answered. While a question waits the composer sends nothing,
  since a new message would leave the task parked, and shows Stop, which cancels the parked task with `CancelTask`.
  New Chat and opening another session leave the task parked on the server.
- A turn that ends `input-required` without a question the client reads, or `auth-required`, is reported as
  unsupported: the chat cannot answer or approve, and such a task holds the session's active-task slot, so the user
  is told to start a new chat. Approval requests are not otherwise detected.
- `ChatView(conversation:agent:kagentViewModel:)` is how `HomeView` shows an agent chat, with `agent` a
  `KagentAgentSummary` and the view model taken from `KagentOpenChatsViewModel.chat(for:conversation:agent:)`, the
  one chat kept for that agent conversation. It renders through the `KagentChatSession` adapter, the agent side of the
  `ChatSession` protocol the unified chat shell renders. Its toolbar's New Chat empties it in place; it has no
  session list of its own. Its transcript and composer are the chat's shared ones: `ChatTranscriptScrollView`,
  `ChatTranscriptList`, `MessageBubbleView` for its messages, `ChatComposerField` with Send and Stop, and
  `UserQuestionView` for questions, with their own models; nothing goes through `AgentStreamUseCase`. A shell call
  reads as the command it ran and its output, as the regular chat's do. Retrying a failed turn is not implemented,
  and the watch of a stream gone quiet asks `latestTaskStatus` rather than `GetTask`, which the repository still does
  not call.
- Render streamed text as data under the rules in `security.instructions.md`. Tool results and agent-authored content,
  the text and choices of a question among them, are untrusted and cannot change app permissions. A remote image a row names is never fetched: its address is the agent's
  choice, and fetching it would hand that server whatever the agent put in it.

## Session Lifecycle

- A kagent session has a lifecycle the server owns: `creating`, `ready`, `suspended`, `failed`, `deleting`, and
  `deleted`, and a failed session carries a reason the server wrote. `ConnectKagentRepository.summary(from:)` maps
  `Session.state` to `KagentSessionState` and `Session.operation` to `KagentSessionOperation`, where the protocol's
  unspecified value reads as no operation, and to `KagentSessionState.unknown` or `KagentSessionOperation.unknown`
  for anything this build does not name. A message needs `READY` with no operation in progress.
- `KagentSessionSummary` turns those two fields into what the surfaces show: `lifecycleBadge` for the chat's row in
  recents, and `lifecycleNotice` with `refusesMessages` for the chat. A recents row badges a session that is not plainly
  ready (`Creating`, `Suspended`, `Failed`, `Deleting`, `Deleted`) and names an operation in progress instead when the
  server reports one (`Suspending`, `Resuming`, `Restoring`), because the operation explains the session better than its
  resting state; a `ready` session with a `delete` in progress is marked `Deleting` and refuses sends like a
  `deleting` one.
- A row's running or waiting mark and its lifecycle badge give way to each other in one order, which
  `KagentSessionSummary.activityMark(for:)` decides. A session that is going away, `deleting`, `deleted`, or with a
  `delete` in progress, keeps its badge over either mark, as going away outranks everything; so does a `failed`
  session, restored or not, because the chat offers nothing there for the mark to lead to. Otherwise the mark takes
  the place of the badge a `creating` or `suspended` session, or one being suspended or resumed, would otherwise
  wear: what the session is doing now is what the reader wants. The failure reason under a row stays whatever is
  marked.
- A chat reopened on a session that failed says so, with the server's reason under it, and a chat on a session that
  is being deleted or has been deleted says that. The notice takes the composer's place, so the chat offers no send
  the server will refuse, and `canSend` is driven by the same view-model check. A `creating` or `suspended` session
  keeps its composer and no chat notice: whether the server wakes one for a message is not settled yet, so a
  refusal there is retried and reported by the send path, as Streaming Turns says.
- A session that refuses messages is not answered for either: a question its transcript ends on keeps the waiting
  row without its Answer button, the notice stays where the composer was, and the chat calls no repository to answer.
- A failure reason is text authored by the server. It reaches the UI only through `KagentSessionSummary`'s
  `displayFailureMessage`, which folds control and bidirectional characters, collapses the text to one line, and cuts
  it at 160 characters with three ASCII periods. The views render it as `Text(verbatim:)` data, never as markup, per
  `specs/security.instructions.md`.
## Relationship To Local Conversations

- This section describes the **legacy kagent mirror**, not the `a2a:` target in `a2a.instructions.md`. A kagent mirror
  is a local `Conversation` like any model chat, and its content also lives on the kagent server, owned by the
  signed-in principal. New mirror writes use `Conversation.kagentAgentModelID(for:)`: the conversation carries the
  bound agent as `kagent:<namespace>/<name>`, which no chat server lists, so an older build shows an unknown model
  instead of sending the chat to the chat server. A marker-guarded one-time migration converts pre-A2A stores to the
  target and context binding described in the A2A spec, then stays out of subsequent mirror writes until #214. A
  migrated row is not reopened through the kagent repository and never falls back to a model chat.
- The session binding is its own synced record, keyed by conversation id: the agent's `namespace/name`, the session id
  (nil until the first message creates one), the last task id the chat saw, the sign-in it belongs to once one has
  been recorded for it, and an `updatedAt`. The sign-in is the kagent server's address and the signed-in principal's
  subject, `KagentAuthManager.signInID`, and no export carries it. It lives in
  `ConversationAgentBindings.json` locally and in the `ConversationAgentBindings` cloud directory, and reconciles like
  folder memberships: newest revision wins, a conversation tombstone removes the binding, and the delete-all and purge
  barriers reject stale payloads. Because it is a separate record, an older build rewriting the synced conversation
  cannot drop it.
- Agent chats reach the same places model chats do: iCloud sync carries the binding as one more record category;
  complete backups carry them in `agentBindings` under backup version 2, and a document with no bindings is written as
  version 1, which older builds still read; drafts, folders, tags and attachments work as for model chats; widgets
  include agent conversations, naming the agent where a model chat names its model and previewing the last message
  that says something rather than a tool's result; and every mirror write refreshes the conversation's Spotlight item.
- The drawer's recents list legacy agent chats beside model chats, and so does its search, which opens a result as
  recents opens it, through `KagentOpenChatsViewModel` and its stream cap. A reserved id that names no agent is not
  opened as a model chat, which would send the transcript to the chat server. `reloadAgentChatsState` makes kagent
  server reads only for `kagent:` rows; an `a2a:` row never queries the kagent endpoint.
- Every row names its target and date; an agent row carries the session's running, waiting and lifecycle state, read
  with the list by `reloadAgentChatsState`: `listSessions` gives the sessions' states, and `activeSessions(agentID:)` is
  asked only for the agents the list holds chats with, when the list loads and when it is reloaded. The bindings are
  read from the device and published before the server is asked for anything, and a read the server does not answer
  leaves the rows what they had. A row's mark comes from the open chat when `KagentOpenChatsViewModel` holds that
  session. Deleting an agent chat sends `deleteSession(id:)` before the local delete, and a session already gone counts
  as deleted; a delete whose binding the list has not read reads it from the device, so an unreachable server never
  leaves a delete to the device alone.
- Keep the visible transcript in the ViewModel while the chat is open. Reopening a session reloads it from the server,
  which stays the source of truth, and the reload replaces the local copy. A chat that opens before the server answers
  — offline, or a load that failed — shows the local copy's rows: the user's text, the reply with its reasoning and
  token usage, and the tool calls with their results, with consecutive calls of one response as one round. After each
  finished turn the chat writes itself into the conversation's messages: the user's text, the reply, reasoning, tool
  calls and results, and token usage. Message ids hash the kagent block ids, so the same block maps to the same
  message across reloads, and a message keeps the time it was first written with. The first message writes the
  conversation and its binding as soon as the server makes the session, so a reconcile during the first turn does
  not give the session a second conversation. A write the store refuses because another writer changed the
  conversation since the chat's base takes what the store holds as its base and writes the transcript over it once
  more, and a conversation the store no longer holds is not brought back. A turn the server ends as unauthenticated, which empties the chat here, writes nothing over the
  conversation it keeps.
- A session has one conversation. New Chat in place and opening another session give the chat a new conversation, so
  a session's turns never land on another session's transcript; a chat opened from the Chats history sends nothing
  until the session its conversation is bound to has been read, because a send would start a new session under the
  old transcript, and it asks again each time the user comes back. When the server no longer holds that session, or will not let this user read it, a
  send starts one under the conversation.
- Sign-out or a server change discards the in-memory transcript, as does a turn or a reload the server answers as
  unauthenticated, but the local conversation and its binding stay on the device. Reconciling `listSessions` after
  sign-in gives a session started in the kagent UI or on another device its conversation, leaving alone a binding
  whose conversation has not reached the device yet; keeps one conversation per session, the one with the most
  messages, moving an open chat from one that goes; names the server's agent on the conversation as well when it differs from the binding's, so the
  two agree; and removes the conversation of a session deleted on the server, but only for a binding recorded under
  the device's own sign-in, so a device signed into another account or
  server leaves the previous one's chats alone. The reconcile changes the device, never the server's sessions, and
  tells the history once. A sign-in change while it runs, or `sessionChanged`, ends it: it records nothing of the
  server's answer under a sign-in it did not start under. `KagentOpenChatsViewModel` runs that reconciliation when the
  root appears and when the session changes, and keeps each open chat in memory for the kagent session, as Leaving And
  Returning describes. Do not add another cache without updating this spec.

## Security Model

- The app never assumes server-side authorization. Creator scoping of `Session` resources is a convenience, not a
  security boundary, and kagent's resource-writing API (`AgentTemplateService`, `HarnessService`, `EgressPolicyService`)
  is unauthenticated and unauthorised by default on the controller.
- Anyone who can reach the kagent API can create or modify those resources on that deployment. The app does not present
  the kagent account as proof that a resource belongs to the user, and does not display "only you" style assurances.
- Treat every agent, its instructions, and its output as content chosen by whoever could reach the server. Agent system
  prompts are not trusted configuration for the app.
- Apply the logging rules in `security.instructions.md`: no tokens, metadata values, request or response messages,
  stream chunks, or prompts in logs, including debug logs.

## Tests

- `KagentTurnA2UITests` and `KagentRepositoryTests+A2UI` cover the A2UI A2A extension in the engine: the renderer
  capabilities on an outgoing message and an answer, the A2UI data parts of a stream and of a stored task, and what
  a batch creates and deletes. `KagentChatViewModelA2UITests` cover the chat folding batches into its store and
  showing one row per batch that creates a surface. `KagentChatViewModelA2UISurfaceTests` cover the rows: a batch
  that updates or feeds data to a surface leaves the rows and the feed's items as they were and changes the surface
  the row shows, a streamed turn places the row where its part arrived among the text, a deleted surface leaves with
  its row, a batch that cannot be read shows one notice and no empty row and says it once when delivered again, a
  transcript load rebuilds the same surface from the stored batches, a turn attached to again rebuilds the surfaces
  of the turns that stay from their batches, and the feed maps a surface row onto a message item.
- Test `KagentAuthManager`, `KagentAPIClient`, and `KagentRepository` against injected doubles under
  `openclient-llm-test/Features/Kagent/`. `KagentAuthTestFixture` is a signed-in session with scripted discovery,
  sign-in, refresh, and revocation; `MockKagentHTTPClient` answers Connect calls without a network. Never contact the
  real deployment from tests.
- `KagentAuthManagerTests` and `KagentAuthManagerSessionTests` cover the refresh race, rejection versus offline, origin
  binding, sign-in, cold-start restore, sign-out, and the reset notification. `KagentAuthInterceptorTests` run the real
  `ProtocolClient` to cover the bearer metadata, the single refresh-and-retry, and the signed-out refusal.
  `KagentOIDCDiscoveryTests` cover the metadata locations, the issuer match across scheme and host case, an explicit
  default port, and a trailing slash, that path case, query, fragment, and repeated trailing slashes stay significant,
  and that a document whose `issuer` differs from the requested one fails as `issuerMismatch`.
  `KagentAuthManagerCallbackTests` cover the callback matching and that cancelling a pending sign-in fails the session
  and resumes it as cancelled.
  `KagentAuthManagerSessionTests` cover that a reset during a sign-in ends it as cancelled, both before the browser opens
  and while the server confirms the user, and that the answer of the sign-in under way then leaves a later sign-in's session
  alone.
  `KagentSettingsViewModelTests` cover the Cancel control returning an abandoned sign-in to the signed-out state, that
  cancelling while the configuration loads ends without an error, and that a reset during a sign-in returns the section to
  signed-out on its own.
- `KagentAPIClientTests` and `KagentRepositoryTests` run the real `ProtocolClient` over the same double for URL
  normalization, call metadata, every error mapping, paging, and message decoding from serialized protobuf.
  The stream-error part of `KagentAPIClientTests` covers a failed end with no details; `KagentErrorTests` covers
  reading a refused send out of the a2a `ErrorInfo` detail, both with and without the pause it asks for, that
  other details and a plain status stay `failedPrecondition`, and that a unary answer ignores the refusal's details.
  `PendingKagentHTTPClient` holds a request open until it is cancelled or times out. `KagentRepositoryStreamTests`
  use `MockKagentStreamHTTPClient`, which answers the first stream frame with scripted gRPC-Web frames, including a
  frame cut short, can close the stream with an error carrying its details, and does so for both refused sends.
- Cover token refresh races, rejection versus offline, origin binding, URL normalization, error mapping, cancellation,
  and that a kagent session produces no local `Conversation` and no sync request.
- `KagentRepositoryTurnTests` run the real `ProtocolClient` over `KagentTurnTransportHTTPClient`, which answers the
  turn's stream and the unary calls around it, to cover the event mapping of recorded frames, `CancelTask`, and
  `ListTasks` paging, `SubscribeToTask`, and that a turn's message goes out under the id the caller chose.
  `KagentRepositoryTests` cover that `deleteSession(id:)` sends `force` and maps a refusal.
  `KagentRepositoryActiveSessionsTests` run the same client to cover the task ids each session's answer carries and
  state `activeSessions` asks for, the pages of every one of those asks, and the task states that become its answer.
  `KagentChatViewModelTests` script `KagentRepository` to cover create-then-send order, stopping a turn, partial
  output on failure, reload without resend, sign-out, and the empty local store, and that the message it shows is the
  message it sent. `KagentChatViewModelResumeTests` cover leaving a turn without stopping its run, catching up in the
  foreground and after the background, attaching to a running turn, the bound on automatic catch-ups, and background
  time, with `MockStreamingBackgroundUseCase`. `KagentChatViewModelLostTurnTests` cover a turn whose stream closed
  before any frame named its task: a session that holds the message the chat sent shows the run and is attached to, a
  session that holds it finished shows the stored reply, a session that does not hold it keeps the notice beside the
  message the user sent, and background time running out on such a turn is settled the same way once the app is back.
  `KagentChatViewModelSendTests` cover a refused send: a busy refusal retried under one message id until it is
  taken, a not-ready refusal retried on the base pause, the backoff within the bound of waits, a send that never
  landing returning to the composer with its row gone and a notice, and a stop during a retry wait ending the turn
  without another ask. The scripted double answers each send from a queue, so a test can refuse once and take the
  retry.
  `KagentChatViewModelActivityTests` cover the cheap check of a returning chat: a session that changed is read again,
  an unchanged one keeps its rows, a failed check waits quietly, a streaming turn checks nothing, and the watermark
  the frames carry forward decides what the check asks for. `KagentChatViewModelStreamWatchdogTests` cover the watch
  of a streaming turn gone quiet: a task the server says moved on is attached to again over a stream closed without
  stopping the run, one that did not move on keeps its stream, an answer no newer than the stream's watermark keeps
  it too, a failed ask says nothing, a run already finished is read back through the lost stream's catch-up, the beat
  keeps asking while silence holds and stops with the turn or the scene, and the ask narrows by the timestamp the
  stream's own frames carried before the wider watermark. The suite drives beats through an injected interval and
  single ticks rather than sleeping.
  `KagentConnectivityManagerTests` cover the wake and path
  triggers with the system left alone: the first path is a baseline, a satisfied path that moved publishes, a burst
  of changes is one event, a path that fell over waits for its return, and a stop drops what had not been published.
  `KagentOpenChatsViewModelTests+Connectivity` drive a `MockKagentConnectivityMonitor` through `KagentOpenChatsViewModel`:
  every open chat catches up on a wake and on a network change, a streaming turn re-attaches, an idle chat runs the
  activity check, and a chat whose scene went to the background waits for its return. `KagentOpenChatsViewModelTests`
  cover the chats it keeps, and its `+History` part the reconciliation: every server session gets a conversation and a
  binding under the device's sign-in, a binding whose conversation is not on the device is left alone, the sign-in is
  recorded on a binding written without one, a sign-in change or `sessionChanged` during a reconcile ends it, a session
  deleted on the server takes only the chats of the device's own sign-in, one conversation per session is kept with the
  open chat moved to it, a renamed agent moves the conversation and the binding, one reconcile tells the history once,
  and a conversation bound to an open session opens that session's chat. Its `+StreamCap` part covers a chat whose turn
  ended leaving the count, and the closed chat catching up when it is in front again.
  `KagentChatMirrorTests` script a repository to cover the local mirror: a finished turn writes
  the transcript into the conversation with its reasoning, tool calls and results, and token usage, and the binding names
  the session and its last task; a second turn and a transcript reload replace the copy; a chat opened from recents
  adopts the session its conversation is bound to; a chat opened offline shows the mirror's rows until the server's
  transcript replaces them. `KagentOpenChatsHistoryTests` cover the reconciliation of the server's sessions into
  conversations and bindings on launch and on session change, the scene and sign-out events forwarded to every open chat
  and the chats dropped on sign-out, what `activity(agentID:session:)` answers from an open chat before the server's
  answer does, and the cap of three streaming chats closing the oldest stream without stopping its run.
  `KagentSessionActivityMarkTests` cover the mark, a state this build does not know showing none, and the lifecycle badge
  giving way to each other; `KagentSessionSectionTests` cover recents' day sections and dates.
  `KagentSessionSummaryTests` cover the lifecycle badge, notice, refusal, and bounded failure reason;
  `KagentChatViewModelLifecycleTests` cover what the chat shows and withholds its send and its answer on for each
  lifecycle state. `ConversationListAgentChatTests` cover the agent chats in recents: the sessions and the running state
  read with the list for the agents it holds chats with, the delete that sends `deleteSession(id:)` before the local
  delete, and the row's target line and lifecycle badge.
