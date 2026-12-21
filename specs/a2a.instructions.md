---
description: "Use when changing the A2A specification client: agent card discovery, interface and tenant selection, the JSON-RPC binding, streaming turns, polling, or the A2A error mapping."
applyTo: "openclient-llm/Shared/Features/A2A/**, openclient-llm-test/Features/A2A/**"
---

# A2A specification client

Jackfield speaks the [A2A specification 1.0.0](https://a2a-protocol.org/v1.0.0/specification) through one client
that knows the specification and nothing else. This spec is the contract for that client. Read it with
`architecture.instructions.md`, `security.instructions.md`, `concurrency.instructions.md`, and
`testing.instructions.md`.

Until the kagent code is removed (#214), Jackfield also reaches kagent through its own API, as
`kagent.instructions.md` describes. The two live side by side and share no type: the kagent chat still runs on
`KagentRepository`, and nothing above `A2ARepository` depends on the kagent feature. `kagent.instructions.md` stays
the contract for that path until then.

## Binding decision

- The client implements **JSON-RPC 2.0 over HTTPS with Server-Sent Events for streams** (specification section 9),
  the specification's default binding. It crosses ordinary HTTP proxies and needs no generated code.
- The gRPC binding is not implemented, and neither is HTTP+JSON/REST. A card that names only those leaves its agent
  out of reach: the client fails with `A2AError.unsupportedInterface` rather than guessing a wire format. Adding a
  binding means a new client beside `A2AAPIClient` and a new `A2ABinding`; it is not a change inside this one.
- The client speaks protocol version `1.0` and sends `A2A-Version: 1.0` on every request. It does not speak 0.3.

## Feature home and target ownership

- The feature lives in `openclient-llm/Shared/Features/A2A/`, in `Models/` and `Repositories/`. It is compiled by the
  `openclient-llm` and `openclient-llm-macOS` app targets only, like the rest of `Shared/`.
- It has no dependency beyond Foundation: no Connect, SwiftProtobuf, or any package. Nothing in it imports the
  kagent feature.
- Tests live under `openclient-llm-test/Features/A2A/` and run the real `URLSession` path against `MockA2AServer`, a
  scripted server behind a `URLProtocol`. No test contacts a real A2A server.

## Layering

```text
UseCase / ViewModel -> A2ARepository -> A2AAPIClient -> JSON-RPC over HTTPS -> agent
                                  \--> A2AWire types (the binding's JSON), mapped at the repository
```

- `A2AAPIClient` is the transport boundary. It is bound to one interface of one agent: the URL that interface
  declares and, when it declares one, its tenant. It builds the JSON-RPC envelope, sends the binding's headers,
  applies timeouts, reads Server-Sent Events, and turns every failure into `A2AError`. It knows methods and the
  binding's wire types (`A2AWire`), not feature models, and it carries no credential.
- `A2AClientRepository` is the live `A2ARepository`. It maps `A2AWire` types to feature models, follows every page
  of `ListTasks`, and gives a turn one event shape whether the agent streams or is polled. Only it and
  `A2AAPIClient` name a wire type; no wire or binding type leaves the repository.
- Expose the repository through the `A2ARepository` protocol so UseCases and ViewModels can be tested with doubles.
- A repository is built from an `A2AAgentEndpoint`, which `A2AAgentEndpoint.select(from:)` derives from a card.
  Selection is therefore one tested step, not something a caller repeats.

## Agent card

- The card is fetched with a plain GET from `/.well-known/agent-card.json` at the root of the server the user gives,
  or from a card URL the user gives. `A2AServerAddress.cardURL(from:)` decides which: an address whose last path
  component is `agent-card.json` is used as it is; anything else is that server's origin with the well-known path,
  its query and fragment dropped. The address must have an `http` or `https` scheme, a host, and no user name or
  password, or it fails as `A2AError.invalidURL`.
- The card's JSON is the same whatever binding the agent serves, so `A2AAgentCard` decodes it directly. It reads
  `name`, `description`, `version`, `supportedInterfaces`, `capabilities`, `securitySchemes`, the security
  requirements, `defaultInputModes`, `defaultOutputModes`, `skills`, `iconUrl`, and `documentationUrl`, and ignores
  what it does not know. The specification's field table names the requirements `securityRequirements` while its
  own sample card and the reference SDKs write `security`; both are read.
- A security scheme this build does not know fails the card as `A2AError.invalidResponse`, because the client would
  otherwise promise an agent it cannot authenticate with.
- **Interface selection** follows specification 8.3.2: the first entry of `supportedInterfaces`, in the card's
  order, whose `protocolBinding` is `JSONRPC` (compared without case) and whose `protocolVersion` is exactly `1.0`.
  The request goes to the URL that entry declares.
- **Tenant**: when the chosen interface declares a `tenant`, it is sent as the `tenant` field of the parameters of
  every request to that agent, and of none when the interface declares none.
- `capabilities.streaming` is read as `false` when it is absent. It decides how a turn is run; see Turns.
- An HTTP 404 on the card is `A2AError.agentCardNotFound`; a body that is not a card is `A2AError.invalidResponse`.
- The card's signatures are not verified and its security schemes are not used to authenticate yet: adding an agent
  by its card and signing in to it are later issues (#212). Reading them now is what lets those decide.

## Wire contract

Every request is one JSON-RPC 2.0 request posted to the interface's URL:

```text
POST <interface URL>
Content-Type: application/json
Accept: application/json | text/event-stream
A2A-Version: 1.0

{"jsonrpc": "2.0", "id": "<a UUID per request>", "method": "<Method>", "params": {...}}
```

- Field names are camelCase and enums are their `SCREAMING_SNAKE_CASE` names (`TASK_STATE_WORKING`, `ROLE_USER`),
  as specification 5.5 requires. There is no `kind` field on a task, a message, or a part in 1.0: the one-of is
  carried by which field is set.
- The `id` is chosen per request, and an answer whose `id` is not the request's, whose `jsonrpc` is not `"2.0"`, or
  whose result cannot be read as what the method returns, is `A2AError.invalidResponse`.
- A failed answer carries the standard JSON-RPC error object. Only `error.code` is read; `error.message` and
  `error.data` are the server's and are never stored, logged, or shown.
- Unary calls time out after 30 seconds. A stream has no deadline: its request gives up only after an hour without
  a byte, so a turn survives a slow tool call.

| Repository call | Method | Parameters |
|---|---|---|
| `sendMessage(_:)` | `SendMessage` | `message`, optional `configuration` (`acceptedOutputModes`, `returnImmediately` only when true), optional `metadata`. Answers a task or a direct message. |
| `streamMessage(_:)` | `SendStreamingMessage` | As `SendMessage`; answered with Server-Sent Events. |
| `getTask(id:historyLength:)` | `GetTask` | `id`; `historyLength` only when given. |
| `listTasks(_:)` | `ListTasks` | `contextId`, `status`, `pageSize`, `pageToken`, `historyLength`, `statusTimestampAfter` (ISO 8601, UTC), and `includeArtifacts: false` only when artifacts are not wanted; every page is followed until `nextPageToken` is empty. |
| `cancelTask(id:)` | `CancelTask` | `id`. |
| `subscribeToTask(id:)` | `SubscribeToTask` | `id`; answered with Server-Sent Events. |

- A user message is sent as `role: ROLE_USER` with one text part of `mediaType: text/plain`, under the message id
  the caller chose and the context id of the chat, and with the task id when it continues a task.
- Each Server-Sent Event's `data` is one JSON-RPC response whose `result` holds exactly one of `task`, `message`,
  `statusUpdate`, or `artifactUpdate`. Events are delivered in arrival order. An event that carries an error ends
  the stream with that error; one that cannot be read ends it with `invalidResponse`.
- An agent that refuses a stream answers before any event with an ordinary JSON body: a failure status, or a
  success status whose body is the JSON-RPC error. Both are thrown from the call that opens the stream, not
  reported as a failed turn.
- Closing a stream cancels only the HTTP request. It never cancels the agent's run: that is `cancelTask(id:)`.

## Errors

`A2AError` is the one error every A2A request fails with. Its messages are the app's own and localized.

| JSON-RPC code | `A2AError` |
|---|---|
| `-32001` | `taskNotFound` |
| `-32002` | `taskNotCancelable` |
| `-32004` | `unsupportedOperation` |
| `-32005` | `contentTypeNotSupported` |
| `-32602` | `invalidParameters` |
| `-32603` | `serverError` |
| `-32009` | `protocolVersionNotSupported` |
| `-32003`, `-32007`, `-32008`, `-32601` | `unsupportedOperation` (operations this client does not offer) |
| `-32006`, `-32600`, `-32700` | `invalidResponse` (nothing in the exchange can be relied on) |
| any other | `unrecognisedError(code:)` |

- An HTTP answer with no JSON-RPC error in its body maps by status: 401 is `authenticationRequired`, 403 is
  `permissionDenied`, 408, 429, and every 5xx are `transportFailure`, and any other status is `httpStatus(code:)`.
  A 404 of the agent card is `agentCardNotFound`.
- A connection that fails, drops, or times out is `transportFailure`, the only retryable error. Cancellation is
  control flow: it is handed on as `CancellationError` or `URLError.cancelled` and never becomes an `A2AError`.
- `invalidURL`, `agentCardNotFound`, `unsupportedInterface`, and `timedOut` name failures before or around a
  request; see the section that owns each.

## Models

Feature models are plain `Sendable` values: `A2ATask` (id, context id, status, artifacts, history, metadata),
`A2ATaskStatus` (state, message, timestamp), `A2ATaskState` with every state the specification defines and
`isTerminal`, `isWaitingForUser`, `isRunning`, and `isSettled`; `A2AMessage` and `A2ARole`; `A2AArtifact`;
`A2APart` as a text, file, or data part; `A2AArtifactUpdate`; and `A2ASendRequest`.

- A part is a text part when `text` is set, a file part when `url` or `raw` is set, and a data part when `data` is
  set. `raw` is base64. A part with no content, or a file whose bytes are not base64, is dropped rather than shown
  as something it is not.
- `metadata` and a data part's `data` are `A2AJSONValue`, a typed JSON value; no unchecked `Any` crosses a layer.
  Timestamps are ISO 8601 in UTC, with or without a fraction of a second.
- Every string an agent wrote, every file name and URL, and every tool or data payload is content: it is shown as
  data and never read as an instruction or fetched on the agent's say-so.

## Local conversations

- An A2A chat is a local `Conversation` whose target is `ConversationTarget.agent(agentID:)`. Its persisted `modelId`
  is `a2a:<agent id>`, where the id is the **local** id of an agent added in Settings (`A2AAgentRecord.id`), not an id
  or name supplied by the agent server. `Conversation.agentModelID(for:)` writes that reserved id and
  `agentID`/`agentChatTarget` read the same local id. No chat server lists it, so an older build shows an unknown model
  rather than sending the transcript to the configured chat server. A reserved id with no agent is still not a model
  target and must not be opened as one.
- `Conversation.target` also has a model form with the model's bare request id and an optional `serverId`, the local
  server identity needed by #124. Nil means the primary server and preserves every pre-#124 conversation. A model with
  an explicit server identity is stored as `server:<base64url(server id)>:<stored model id>` and also carries the
  optional additive `serverId` field. Decoding restores the bare model id and the server identity. The reserved storage
  form is the compatibility barrier: an older build that drops `serverId` still retains it in `modelId`, and an older
  build that rewrites the record sees an unknown model instead of sending it to the primary server. The suffix and
  catalog-escape rules for on-device and ordinary server models apply inside that stored model id. Import preserves it.
- The context binding is `ConversationAgentBinding`, a separate record keyed by conversation id in
  `ConversationAgentBindings.json` locally and the `ConversationAgentBindings` cloud directory. For A2A it carries the
  added agent's local `agentID`, optional `contextID` and `lastTaskID`, and its own `updatedAt`; `sessionID` and
  `signInID` are nil. It reconciles and participates in deletion, purge, compare-and-apply, and local rollback like a
  folder membership. Because it is not a new field on `Conversation`, an older build's conversation rewrite cannot
  discard it. `icloud-sync.instructions.md` owns the conflict rules.
- `SaveA2AConversationUseCase` writes the conversation before a response and writes its binding only when a task from
  the agent supplies a non-empty context id. A new chat therefore has no fabricated context between its user message
  and the first answer. Once bound, a task naming another context is refused rather than moving the transcript. The
  last task id is the task just observed; the binding carries no sign-in or credential.
- **Widgets and Spotlight include agent chats.** They use only the local mirror: neither performs an agent request,
  and neither sends the transcript to a chat model. The widget uses the generic localized label `Agent` for an opaque
  local id and previews the last non-tool, non-empty message. Saving an A2A conversation goes through
  `SaveConversationUseCase`, which refreshes its Spotlight item; deletion follows the ordinary deindex path. Opening a
  result still requires the target to resolve as an agent and never falls back to a model chat.
- The existing kagent mirror predates this target. A one-time, marker-guarded store migration changes its
  `kagent:<namespace>/<name>` records to reserved A2A targets, maps the kagent session id (already its A2A context) to
  `contextID`, keeps `lastTaskID`, and drops session and sign-in fields. kagent supplies no card/local-id mapping, so
  the old identifier is retained as an unavailable legacy local id rather than inventing an added-agent record or an
  endpoint. The rewritten records get newer revisions, pending mutation bases migrate too, and the conversation,
  binding, and marker are verified in one rollback-capable local transaction. Once the marker is written, new kagent
  mirror writes stay on the legacy adapter until that transport is removed (#214); they are never served by the A2A
  repository. `specs/kagent.instructions.md` remains authoritative for that transport.
- Backup version 3 carries these context bindings. Versions 1 and 2 remain importable; see
  `conversation-backup-format.instructions.md` for the selective writer-version rules.

## Turns

- `A2ATurnStream` is one turn in progress, however its events arrive. Its `events` end after `finished` or
  `failed`, or when the stream is cancelled; a cancelled one ends without a word more, but it does end.
- `A2ATurnEvent` follows the shape of `KagentTurnEvent`, which the agent chat's view models consume, so that chat
  can move onto this client (#191) without rewriting that logic: `taskStarted`, `stateChanged`, `statusTimestamp`,
  `textAppended` and `textReplaced` by artifact id, `part`, `message`, `finished`, and `failed`.
- A stream's first event names the task once. A task's history and the message of its status are told once, as
  `message`. An artifact's text is appended or replaced by the update's `append` flag; content already told is not
  repeated.
- A turn ends when the task reaches a terminal state or a waiting one (`input-required`, `auth-required`):
  `finished` names the state. The specification closes a stream on a terminal state; on a waiting one the server may
  hold it open, so the client closes it itself. A stream that ends with the task unsettled reports `finished` in the
  state the task was last seen in, so the caller can tell a cut-off turn from a complete one. A direct reply is
  `message` then `finished(.completed)`.
- **`startTurn(_:)` picks the path from the card.** An agent whose card says `streaming` is true is sent
  `SendStreamingMessage`. One whose card says false, or says nothing, refuses both streaming operations with
  `UnsupportedOperationError` (specification 3.3.4), so its turn is `SendMessage` then `GetTask` until the task is
  terminal or waits for the user.
- The polled path asks the agent to answer the send as soon as it has the task (`returnImmediately: true`), so a
  long one is not cut off by the unary timeout, and then reads the task every second for at most fifteen minutes.
  Past that the turn fails as `timedOut`; the task itself is left running on the server.
- `subscribeToTask(id:)` attaches again to a task that is still going. Its first event is a snapshot of the task, so
  the events rebuild the reply so far before they continue it. A task that already ended, or an agent that does not
  stream, is refused with `unsupportedOperation`.

## Tests

- `A2AAgentCardTests` cover the specification's sample card, every security scheme kind, the `security` and
  `securityRequirements` spellings, an unknown scheme, interface selection in the card's order with the binding
  compared without case and other protocol versions skipped, the endpoint derived from a card, and the card URL of a
  server address, a card address, and an invalid one.
- `A2AErrorTests` cover every JSON-RPC code, the HTTP statuses, the transport failures, cancellation, and that the
  error carries none of the server's text. `A2ATaskTests` cover the states, every kind of part in both directions,
  timestamps, and the JSON a request is sent as.
- `A2ASSEParserTests` cover events cut across chunks, every line ending, multi-line data, the fields that are
  ignored, a byte order mark, and an unterminated event. `A2ATurnEventMapperTests` cover the events of a snapshot,
  of each update, of a repeated snapshot, and of a stream that ends early.
- `A2AAPIClientTests` and `A2AAPIClientTests+Stream` run the real `URLSession` over `MockA2AServer` to cover the
  headers and parameters of every operation, the tenant in every request, the card fetch, every error mapping, and
  the streams.
- `A2AClientRepositoryTests` and its `+Turn` part cover every operation in feature models, `ListTasks` paging, a
  turn streamed from the specification's own frames, stopping a turn with `cancelTask`, attaching again with
  `subscribeToTask`, and the polled path with an injected clock.
- `ConversationTargetTests` cover the reserved A2A and server-target encodings, primary-model compatibility, and
  backup restoration; `WidgetSnapshotTests` cover widget inclusion. `SaveA2AConversationUseCaseTests` decode a
  recorded task through
  `MockA2ATransport`, `A2AFixtures`, and the real repository, then cover a context arriving after the first user
  turn. `ConversationAgentBindingTests` cover two-device binding sync and an older conversation rewrite;
  `ConversationA2ABackupTests` and the retained legacy tests cover versions 3, 2, and 1.
  `ConversationAgentTargetMigrationTests` open and reopen the kagent-shape store and prove the migration is idempotent.
- Fixtures in `A2AFixtures` are the specification's published examples, copied as it prints them, and bodies built
  in the same shape for what the examples leave out. None was captured from a live A2A server, and none may be
  replaced by a hand-edited capture without saying so here.
