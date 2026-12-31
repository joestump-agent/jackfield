---
description: "Use when changing the A2A specification client: agent card discovery, interface and tenant selection, the JSON-RPC binding, streaming turns, polling, the A2A error mapping, or the kagent plugin layer that rides A2A turns."
applyTo: "openclient-llm/Shared/Features/A2A/**, openclient-llm/Shared/Features/Kagent/**, openclient-llm-test/Features/A2A/**"
---

# A2A specification client

Jackfield speaks the [A2A specification 1.0.0](https://a2a-protocol.org/v1.0.0/specification) through one client
that knows the specification and nothing else. This spec is the contract for that client. Read it with
`architecture.instructions.md`, `security.instructions.md`, `concurrency.instructions.md`, and
`testing.instructions.md`.

Jackfield reaches its agents through this client. The kagent plugin layer (`Shared/Features/Kagent/`) reads the kagent
extension wire formats that ride A2A turns: human-in-the-loop questions, token usage, tool calls, thinking and A2UI.
The agent chat engine and models that consume them (`A2ATurnEngine`, `AgentTurnEvent`, `AgentChatBlock`) live under
`Shared/Features/A2A/`. The agent path is `A2ARepository`, built per saved agent card; the engine tests run over an
`A2ARepository` double. See the kagent plugin layer section below.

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
- Tests live under `openclient-llm-test/Features/A2A/` and run the real client path over `MockA2ATransport`, a
  scripted transport the client is built with. No test contacts a real A2A server.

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
- An agent's answers are decoded and mapped off the main actor, because one transcript can be megabytes long:
  `A2AAPIClient`'s requests, the repository operations that answer feature models, the grouping of tasks into chats
  (`A2AChatListUseCase`), and the mapping of tasks to transcript rows (`A2ATurnEngine.transcript(from:)`) are
  `@concurrent`. A caller checks for a changed chat, a new turn, and cancellation after the wait, as it does after
  any request, and applies the rows and A2UI surfaces on the main actor.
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
- The card's signatures are not verified. The app stores one agent record per card, previews the fetched card before saving, and binds credentials to that agent's endpoint origin only.


## Agent list and sign-in

- `A2AAgentStore` keeps an observable snapshot in memory (`A2AAgentSnapshot`): the saved agents, and whether each sign-in is usable, missing or unreadable. `listAgents()` and `isSignedIn(_:)` read only it, so a view's body makes no Keychain read and decodes no agent list, and an open chat and the picker follow a sign-in or sign-out by themselves. Only code that acts on a credential reads the credential: `header(for:)` on every request, and `hasValidCredential(for:)` and `signedInPrincipal(for:)` for the Agents page. Neither belongs in a view's body.
- `refreshAgents()` reads the stored agents again, with the migrations and the retried cleanups below, and then refreshes the snapshot. It runs at launch, when the app returns to the foreground, after a data reset, and at the start of every save, delete and sign-out and after a credential is saved. `publishSnapshot()` refreshes the snapshot alone and writes nothing: at the end of those changes, when a sign-in or a token refresh settles (stored, rejected or failed), and when a request finds no usable credential. It must stay free of writes, because a token refresh verifies the entry it stored after its own settles.
- A Keychain read that fails leaves a sign-in `unreadable`, which `isSignedIn(_:)` does not call signed out: the chat stays usable, and a send that still cannot read the credential fails with its own error.
- Settings owns an **A2A Servers** page that stores a list of agent cards in `SettingsManager`, while credentials stay in `KeychainManager`. Agent records keep card ids and legacy ids; credentials use a separate shared credential key so records that use the same sign-in also use the same Keychain entry.
- An agent's id is derived from its card: the card URL in its normalized form (lowercased scheme and host, the scheme's default port dropped, query and fragment removed, a trailing slash kept only at the root) and the tenant the chosen endpoint names, hashed into a UUID. Two devices that add the same agent derive the same id without the agent records being synchronized, so an agent chat's `a2a:<agent id>` target and its binding's `agentID` agree across devices.
- A credential key contains the normalized endpoint origin and the complete authentication identity: API-key scheme name, header and location; Bearer scheme name and header; or normalized OpenID Connect issuer plus a sorted canonical fingerprint of the effective scopes. Empty scopes select `openid profile email offline_access`; otherwise exact, case-sensitive values are deduplicated in request order and exactly one `openid` is ensured. The authorization request uses that ordered effective array, while the key encodes the sorted scope count and elements with the existing length-prefix scheme. Different effective scope sets never share an OIDC credential. Issuer paths remain percent-encoded, so an encoded `%2F` is not treated as a literal `/`. API-key locations therefore cannot accidentally share a credential. Legacy ids and their credential-key provenance stay on the record so migration does not merge unrelated schemes, and agent chats written with legacy ids remain findable. A host sign-in also includes the agent id and selected token in its storage identity: the host setting is shared, but different host-sign-in agents and different access/ID-token choices never share tokens.
- A record saved before the id was derived from its card is re-keyed to the derived id when the agents are refreshed, only after its credentials and OAuth metadata can be migrated to the shared credential key. Destination entries are written before selected legacy entries are removed. When the old id and the shared key both hold a valid credential, the shared key's is kept and the entry under the old id is removed, so the record is re-keyed rather than left to retry on every refresh. Legacy entries are migrated only when their provenance establishes the same normalized identity and scope fingerprint; host-sign-in entries additionally remain within the same agent and token-choice identity. A failed Keychain read or required write leaves the old record and entries in place for a later retry; a failed read is never treated as an absent entry. Valid legacy credentials remain usable as fallback when the canonical entry is absent, mismatched, empty, unreadable or failed, but are promoted only after a successful write. Cleanup removes only the selected credential and identical duplicates, never a different valid credential or the only usable metadata. Two records that derive the same id are one agent added twice: the newest record stays, carrying every legacy id and their provenance.
- A user may add an agent from either a server URL or a direct card URL. The app fetches the card first, shows the agent's name, description, and skills, and only saves after confirmation. The preview names the endpoint host the credentials will travel to; when it differs from the host the card was fetched from, the save waits for the user to confirm that host. For an OpenID Connect agent the preview also names the sign-in provider's host, because a card can name any provider. The preview offers an existing sign-in only when the same credential key and validity rules used by authenticated requests find a usable credential.
- A card with no `security` requirement normally needs no sign-in, but a gateway can require a token that the card never names. When the card has neither `securitySchemes` nor security requirements, the preview offers **Sign in with OpenID Connect for this host** and an issuer field. The issuer is validated as a secure OpenID Connect URL (HTTPS, or plain HTTP only on a loopback host), with no user name, password, query, or fragment; the agent endpoint must be HTTPS because it will carry credentials. Saving declares `<issuer>/.well-known/openid-configuration` as the discovery URL and stores the issuer as a non-sensitive host setting keyed by the endpoint origin (scheme, host, and port). Later cards on that origin inherit the setting automatically. The setting supplies authentication metadata only; tokens remain in each agent's Keychain record and are still sent only to that agent's endpoint origin. The setting is shared, but host credentials are not. A card with an explicit empty requirement `{}` remains anonymous and does not inherit the host setting. The `security` list otherwise holds alternatives: Jackfield skips the empty entries and satisfies the first non-empty requirement. Within that requirement every key names a scheme the card declares — a requirement that names a scheme the card does not declare is refused — and the agent record carries one credential, so a requirement that names several schemes at once is refused clearly. An empty requirement `{}` names no schemes, which allows anonymous access.
- A card whose chosen requirement names an `apiKeySecurityScheme` stores the secret in the Keychain under the shared credential key and sends it where the card's scheme places it: in the header name the card declared, as a query item, or as a Cookie header. A query item carries `+` as `%2B`, because many servers read a query as form-encoded where `+` is a space, and a Cookie value is percent-encoded with the characters RFC 6265 cookie values allow unquoted, so a `;` in the key cannot end the cookie early.
- A card whose chosen requirement names an HTTP auth scheme is supported only when `scheme` is `Bearer` (case-insensitive). The token is stored in the Keychain and sent as `Authorization: Bearer <token>`.
- A credential-bearing agent reached over plain http is refused before saving, because the credential would travel in clear text; an agent that sends no credential is accepted over http.
- A card whose chosen requirement names `openIdConnectSecurityScheme` signs in through the shared AppAuth authorization-code flow with PKCE, using the issuer URL the card declares. The flow code is shared with kagent, and records with the same credential key share the sign-in. Discovery fetches the URL the scheme declares as it is, because that URL is already the discovery document's, and validates the document's `issuer` against the URL it was fetched from per OpenID Connect Discovery §4.3: scheme and host compare without case, an explicit default port names the same authority, and one trailing slash carries no meaning. The discovery URL and every endpoint the document returns — issuer, authorization, token, and revocation — must be https, with plain http allowed only on a loopback host, because the sign-in credentials travel through them; a loopback host is `localhost` with an optional trailing dot, the IPv6 literal `::1`, or an IPv4 literal in 127.0.0.0/8 written as four numeric octets, so a hostname that merely starts with `127.` is not loopback; a discovery URL that is not is `A2AError.invalidURL`, and a document with an unusable endpoint is `A2AError.invalidResponse`. The scopes the requirement asked for are requested with `openid` ensured, falling back to the defaults when the requirement named none. Signing in is offered from the Agents page and from the chat target picker. Authorization flows are cancelled only for their own credential key and generation; cancellation is control flow, not a sign-in failure, and late callbacks cannot store credentials.
- A host sign-in also says which token the host is sent: the access token, the default, or the ID token. Some gateways decide by claims a provider puts only in the ID token, such as the person's groups. The preview keeps offering the choice on a host whose sign-in is already saved, and it applies to the agent being saved and to later ones on that origin that inherit the host setting, without transferring credentials. An agent that is sent the ID token also requests the `groups` scope when the provider's discovery document lists it in `scopes_supported`. The ID token and the expiry it states are kept in that agent's Keychain record under its agent-specific credential key, and refresh follows that expiry, not the access token's. A sign-in or refresh whose response has no usable ID token fails; after a refresh the agent reads as needing sign-in, and neither an expired ID token nor the access token is sent in its place. A refresh keeps the ID token the stored sign-in already holds unless the response carries a new one, so refreshing for an agent that is sent the access token never removes the sign-in an ID-token agent on the same credential key relies on, and an ID-token refresh that returns no usable ID token keeps the refreshed access and refresh tokens for those agents. A card that declares its own OpenID Connect scheme is always sent the access token.
- Adding an agent whose card is already saved replaces its record and keeps every legacy id and credential provenance. When the new record changes the authentication method, the endpoint's origin, scheme identity, OpenID Connect issuer, effective scopes, or host-sign-in agent/token identity, the old shared sign-in is invalidated and revoked only if no remaining record uses that identity; otherwise the sign-in stays for records with that identity and is never used by the changed record, so nothing issued for the old endpoint reaches the new one. Sign-in managers and refresh operations are coordinated by credential key, generation and the exact credential snapshot, including endpoint, issuer, scopes and token choice, never by agent id alone. A refresh joins the single in-flight operation for the same credential key, storage and metadata entries and credential snapshot; records that share a sign-in share that one request whatever manager generation or token choice they have, so a refresh token is never spent twice at once. A joining refresh uses one error-mapping and cleanup path, and rejects commits after invalidation, identity/metadata changes or a credential snapshot change. A stale operation cannot overwrite or delete newer credentials, and a sign-in or refresh that outlives its record and credential identity stores nothing. A refresh that the token endpoint rejects outright drops only the expired credentials for that still-current snapshot, so the agent reads as needing sign-in; a rejected refresh never deletes newer credentials, and transient failures retain them.
- Deleting an agent revokes its OpenID Connect tokens at the authorization server (RFC 7009), whose form body carries a `+` in the token as `%2B` so a server reading the body as form-encoded receives the same token, and then removes matching canonical and legacy entries for the shared identity only when no remaining record uses that identity; tokens the server has already revoked are never put back when a later local step fails, so the record stays and reads as needing sign-in; otherwise it removes only exclusive legacy entries and leaves the shared sign-in available. A sign-in whose browser flow outlives the identity drops the metadata and credentials the flow stored, so a delete mid-flow leaves no orphaned records behind.
- Signing out, removing an agent and saving one that replaces another sign-in are asynchronous, because the authorization server is asked to revoke the tokens first and nothing on the main actor waits for it. The request has 12 seconds. Only after the server confirmed it are the local entries deleted, then the record, and only then is `.a2aAgentDidDelete` posted; when it did not, the entries, the record and the ids to retry all stay and the Agents pages say that it failed. Such changes run one after another, so each reads what the last one left. While a sign-in is being revoked, requests of the agents that share it are refused as needing sign-in and its managers are cancelled, so no refresh can store new tokens behind the revocation. Refreshing the agents never revokes anything. The agent's row and details page show progress meanwhile, and a second tap on Sign Out or Remove starts nothing.
- OAuth 2.0 metadata schemes, mTLS, unknown HTTP auth schemes, and any unknown security scheme are refused before the agent is saved, with a localized reason that does not expose server text.
- The authenticated transport validates the request origin before adding a header. If the request URL does not match the saved agent endpoint origin exactly by scheme, host, and port, the request is refused instead of sending another agent's credential.
- The chat target picker includes the saved A2A agents alongside the existing kagent agents while the kagent feature still exists.
- The picker's Models and Agents sections are one single-choice list: exactly one row, the chat's current target, carries the checkmark and the `.isSelected` accessibility trait, whether it is a model or an agent. A model the chat left for an agent is not marked.
- The Agents page lists each saved agent as a row that opens its details page, with the agent's sign-in status under its name. The details page shows the sign-in status and who the agent is signed in as, the sign-in method and its saved settings (sign-in provider host, token sent, scopes, header, key location, security scheme), the connection details saved from the card (card URL, endpoint, tenant, streaming, agent id), the card as its server serves it now (version, interfaces, capabilities, default input and output modes, documentation link), fetched when the page opens and shown as an error with Try Again when it cannot be read, and the skills saved from the card. It offers Sign In or a credential field, Sign Out, and Remove Agent after a confirmation, and returns to the list once the agent is removed.
- Who an OpenID Connect sign-in is for is the first of the ID token's `preferred_username`, `email`, `name` and `sub` claims that holds text. A sign-in or refresh whose response carries an ID token keeps that label as `principal` in the agent's Keychain record, and a refresh without one keeps the label already stored, so an agent that is sent the access token can show who it is signed in as without keeping the ID token itself. A sign-in stored before the label was kept reads it from its stored ID token, when it has one.
- The picker and the Agents page offer **Sign In** for an OpenID Connect agent only while it has no credential the send path can use, which the picker reads through `A2AAgentStoreProtocol.isSignedIn(_:)` and the Agents page through `hasValidCredential(for:)`, both under the agent's credential key; a signed-in agent on the Agents page offers **Sign Out** instead. An agent chat whose agent needs a credential it does not hold says so in place of the composer, naming the agent and where to sign in, rather than leaving Send silently disabled.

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
- A failed answer carries the standard JSON-RPC error object. `error.code` is read, and of `error.data` only the
  typed detail of a refused send (see Errors); `error.message` and the rest of `error.data` are the server's and are
  never stored, logged, or shown.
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

kagent refuses a message for a context whose previous task is still running, and does so in two ways, both under
`-32004`:

- a bare `-32004`, answered at once, which nothing tells apart from an operation the agent does not implement;
- a `-32004` whose `error.data` holds a `google.rpc.ErrorInfo` of domain `a2a-protocol.org` with
  `metadata.reason` `KAGENT_SEND_NOT_ACCEPTED`, answered after it held the message for ten seconds. It is
  `sendNotAccepted(retryAfter:)`, with the pause of `metadata.retryAfterMs`. The detail is read from the array the
  specification describes or from a single object; one that cannot be read leaves the error of the code.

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
  added agent's local `agentID`, optional `contextID` and `lastTaskID`, the agent's card URL, and its own `updatedAt`;
  `sessionID` and `signInID` are nil. The card URL lets a device that added the same agent independently re-find it
  while the conversation still names an id another device's store gave it. It reconciles and participates in deletion,
  purge, compare-and-apply, and local rollback like a folder membership. Because it is not a new field on
  `Conversation`, an older build's conversation rewrite cannot discard it. `icloud-sync.instructions.md` owns the
  conflict rules.
- `SaveA2AConversationUseCase` writes the conversation before a response and writes its binding only when a task from
  the agent supplies a non-empty context id. A new chat therefore has no fabricated context between its user message
  and the first answer. Once bound, a task naming another context is refused rather than moving the transcript. The
  last task id is the task just observed; the binding carries no sign-in or credential.
- **Widgets and Spotlight include agent chats.** They use only the local mirror: neither performs an agent request,
  and neither sends the transcript to a chat model. The widget uses the generic localized label `Agent` for an opaque
  local id and previews the last non-tool, non-empty message. Saving an A2A conversation goes through
  `SaveConversationUseCase`, which refreshes its Spotlight item; deletion follows the ordinary deindex path. A result,
  widget or link opens the local copy at once and synchronizes only when there is none. Opening a
  result still requires the target to resolve as an agent and never falls back to a model chat.
- The existing kagent mirror predates this target. A marker-guarded store migration changes its
  `kagent:<namespace>/<name>` records to reserved A2A targets, maps the kagent session id (already its A2A context) to
  `contextID`, keeps `lastTaskID`, and drops session and sign-in fields. kagent supplies no card/local-id mapping, so
  the old identifier is retained as an unavailable legacy local id rather than inventing an added-agent record or an
  endpoint. The migration runs on every read rather than once per store, so a `kagent:` record that syncs in after an
  earlier pass found the store empty is migrated when it arrives. Each rewritten record keeps the revision it was
  written with plus the smallest tie-break, pending mutation bases migrate too, and the conversation,
  binding, and marker are verified in one rollback-capable local transaction. Once the marker is written, new kagent
  mirror writes stay on the legacy adapter until that transport is removed (#214); they are never served by the A2A
  repository. `specs/kagent.instructions.md` remains authoritative for that transport.
- The agent identity migration runs with it: a conversation's `a2a:` model id and its binding's `agentID` move from
  the id a device's store happened to give an agent to the id its card derives, matched by the record's current id,
  the ids it carried before, or the card URL a binding names. A binding that names no card URL takes it from the
  record it resolves to.
- Backup version 3 carries these context bindings. Versions 1 and 2 remain importable; see
  `conversation-backup-format.instructions.md` for the selective writer-version rules.

## Turns

- `A2ATurnStream` is one turn in progress, however its events arrive. Its `events` end after `finished` or
  `failed`, or when the stream is cancelled; a cancelled one ends without a word more, but it does end.
- `A2ATurnEvent` follows the shape of `AgentTurnEvent`, which the agent chat's view models consume, so that chat
  can move onto this client (#191) without rewriting that logic: `taskStarted`, `stateChanged`, `statusTimestamp`,
  `textAppended` and `textReplaced` by artifact id, `part`, `message`, `finished`, and `failed`.
- A stream's first event names the task once, and the context it runs in: `taskStarted` carries both, so a new chat
  keys itself by the server-assigned context as soon as the first frame arrives, a status update included. A task's history and the message of
  its status are told once, as `message`. An artifact's text is appended or replaced by the update's `append` flag;
  content already told is not repeated.
- A turn ends when the task reaches a terminal state or a waiting one (`input-required`, `auth-required`):
  `finished` names the state. The specification closes a stream on a terminal state; on a waiting one the server may
  hold it open, so the client closes it itself. A stream that ends with the task unsettled reports `finished` in the
  state the task was last seen in, so the caller can tell a cut-off turn from a complete one; the stream bridge
  (`agentEvents(from:taskID:)`) reads that as `finished(.interrupted)`, so the chat keeps the partial reply and catches
  up on the run instead of reading the turn as over. A direct reply names the
  context it answered in, then is `message` then `finished(.completed)`.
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
- **Transcript ids.** A2A scopes artifact ids to a task, and agents commonly send `artifact-1` in every task, so a
  transcript row's id names its task first. `AgentTranscriptID` is the one type that builds and reads them: the reply
  of an artifact is `<taskID>/<artifactID>`, its thinking `<taskID>/<artifactID>/thought`, the tool call or result of
  its part `i` `<taskID>/<artifactID>/<i>`, an A2UI batch of part `i` `<taskID>/<artifactID>/a2ui/<i>`, the status
  message `<taskID>/status`, the end-of-turn notice `<taskID>/end`, and a user message the server gave no id
  `<taskID>/history/<i>`. A user message keeps its A2A message id as it is, which is what a lost turn is found by.
  The stream bridge (`agentEvents(from:taskID:)`) and the stored reader (`KagentTurnEventMapper`) build ids through
  that type alone, so a stream and a reloaded task name a row the same and a task snapshot lands on the rows its
  stream made. The bridge takes the task id from the stream's first `taskStarted` and scopes every id after it; an
  id-carrying event that arrives before any task is known keeps the bare id the server gave.

## Open chats and contexts as chats

An agent's chats are its A2A contexts. A context is the collection of interactions a message belongs to, and the chat list, the chat, and its transcript are all read through the context's tasks.

- The agent chats that are open live in `A2AOpenChatsViewModel`'s successor, keyed by A2A context id. One chat is kept per context, plus one unsaved new chat per agent until its first message names a context; an agent's screen shows the chat of its current context. Leaving a chat, starting a new one, or opening another context from History leaves the previous chat as it is, still streaming; returning to it shows the same chat with nothing lost. Until the kagent feature is removed, this owner reuses the kagent machinery (`maximumStreamingChats`, `chats[conversation.id]`, the reconcile passes, and the stream cap).
- At most `maximumStreamingChats` (three) chats stream at once across the app. When the cap is reached the oldest stream is closed with `A2ATurnStream.cancel()`, which closes what feeds it but does not stop the agent's run on the server; its state then comes from the tasks' states below, and reopening the chat attaches to the run again through `subscribeToTask(id:)`.
- The chat on screen is exempt from the cap and is never released; chats that are neither on screen nor streaming, and hold no unsent draft, are released when another agent chat takes the screen or the app goes to the background. `ChatView` reports the agent chat its session renders, on appearance and whenever the session changes, and reports none for a model chat. Looking a chat up with `chat(for:agent:)` has no effect on visibility: `HomeView` does it on every render, for the conversation it opened, which the target picker, New Chat, or an adopted conversation may already have left behind.
- The running and waiting marks a chat-list row shows are derived per context from the contexts' tasks (`A2ATaskState.isRunning`, `isWaitingForUser`), so two contexts of one agent each read as running or waiting on their own. `A2AContextActivity.derive(contextID:from:)` names one context's mark, and the list reads every context through `listTasks` for the agents it holds chats with.
- A chat whose agent is removed from the agent store drops its live state the way a sign-out drops a chat's session: its stream closes without stopping the run, its running mark goes, and its local transcript copy and binding stay on the device. A context the agent is later re-added under is found again by its transcript.
- The agent's chat list is `ListTasks` with no context and no artifacts. `A2AChatListUseCase` asks for every task of an agent — an empty `contextId`, `includeArtifacts: false` — and follows every page, because `ListTasks` returns newest first (specification 3.1.4). The tasks are grouped by `contextId`: one group is one chat. A task with no context names no chat and is left out of the grouping.
- Order inside a group comes from the tasks' histories. A task's place in its context is its newest history timestamp, falling back to its status timestamp; groups are ordered by their newest task. This is what keeps a chat's rows in the order the agent worked, not the order the server happened to page them.
- A chat has no server-side name: its title is local. The title is the first user message the tasks' history kept, trimmed and bounded; when the history did not keep it — the specification does not guarantee every message is kept in a task's history (specification 3.7) — the title falls back to the first artifact text. A chat is never named by the server.
- Opening a chat loads its transcript with `ListTasks` for its context. The context narrows the read to one chat, and `historyLength` is left to the server so the whole conversation comes back. The transcript is rebuilt from the tasks' histories and artifacts, then written over the local conversation copy. A chat the device holds a copy of shows it from the moment it opens: the copy stays on screen while the server is asked (`TranscriptState.refreshing`), the server's transcript replaces it when it lands, and a read that fails leaves it there with the failure and Retry above it. Retry is disabled while a turn runs, because the transcript would replace the turn's rows. Only a chat with no saved rows shows `loading`. A2UI surfaces and open questions are not in the copy, so they appear when the read ends.
- A message sent during a refresh shows at once and is held until the refresh ends, then sent once. Its rows follow the server's transcript, which does not know them. A refresh that fails holds nothing back. When the server's copy shows that the last turn waits for an answer or still runs, or the read is refused as signed out, the message returns to the composer unsent, because sending it would leave that turn parked or be refused.
- The first answer names the context. A new chat has no context id until the agent's first answer carries one: the
  chat takes it from the first stream frame that names it and keys the open chat by it as soon as it arrives, so the
  turn's binding names it even when the follow-up task read fails, and a stream that closes mid-reply is caught up on
  the session instead of reading as interrupted. The chat sends the context on every later message, so the agent keeps
  the conversation in one context. A turn answered with a `Message` and no `Task` belongs to no context that can be
  listed, so it stays in the local conversation and names no context of its own.
- Deleting a chat is local only. A2A has no call that deletes a context, so the agent's copy of the conversation
  stays. The delete confirmation says so: an agent chat's dialog reads that the agent's copy stays with the agent. A
  context the server no longer returns keeps the chat's local place, because nothing on the server says a context was
  deleted. The chat's binding stays behind with it, as the tombstone of its agent context: the recents reconcile
  skips a context a binding names, so the deleted chat does not come back on the next reload while the agent still
  lists the context.

## kagent plugin layer

The kagent plugin layer lives in `openclient-llm/Shared/Features/Kagent/`, in `Models/` (the question types and
`KagentHarnessMarker`) and `Repositories/` (`KagentTurnEventMapper`).
It is compiled by the `openclient-llm` and `openclient-llm-macOS` app targets only. The agent path is `A2ARepository`,
built per saved agent card. The turn event types below
(`AgentTurnEvent`, `AgentTurnStream`, `AgentTurnState`, `AgentToolActivity`, `AgentTranscript`) and the agent chat
models live in `openclient-llm/Shared/Features/A2A/Models/`. The plugins below are organized so the extension framework of #215 can
slot them in.

### Turn events and the bridge

- `AgentTurnEvent` is the event shape the agent chat's view models consume: `taskStarted`, `stateChanged`,
  `textAppended`, `textReplaced`, `thoughtAppended`, `thoughtReplaced`, `toolCall`, `toolResult`, `a2ui`,
  `questionAsked`, `usageReported`, `statusTimestamp`, `finished`, and `failed`. `AgentTurnStream` is one turn in
  progress, however its events arrive.
- `agentTurnStream(from:)` bridges an `A2ATurnStream` to a `AgentTurnStream`, and `agentEvents(from:)` maps each
  `A2ATurnEvent` to the `AgentTurnEvent`s it carries: a data part whose metadata `part-type` is `function_call` or
  `function_response` becomes a tool call or its result, an A2UI part becomes an `a2ui` batch, and a message becomes a
  thought, text, question, or usage report as its metadata says. Tool calls are read by
  `KagentTurnEventMapper.toolActivity`, the same reading a reloaded task gets.
- `KagentTurnEventMapper` maps the A2A feature models to agent turn events and transcript entries. It is
  the one place that names the wire shapes of the kagent extensions.

### Plugins

- **Human-in-the-loop** (#133): a question is an `ask_user` tool call under the extension
  `https://kagent.dev/extensions/hitl/v1`. A task whose status message carries a data part of that extension and type
  `ask_user_request` is a question; the answer is a user message with a data part of type `ask_user_response` whose
  metadata maps each question to its answers. The chat shows the question automatically, including when a waiting
  question is restored from a session, collects the answers, and sends them as the next turn. Dismissing or lowering
  the sheet only hides it and leaves the question pending; the transcript's Answer row reopens it. Skip Question still
  explicitly declines the question.
- **Usage** (#218): token usage rides the task metadata under `https://kagent.dev/extensions/usage/v1` and the artifact
  metadata under `kagent.dev/a2a/usage`. A finished turn stamps its usage onto the last agent text block.
- **Tool calls** (#216): a tool call is a data part whose metadata has `kagent.dev/a2a/part-type` `function_call`, and
  its result is one whose metadata has `function_response`. The payload holds the call (`id`, `name`, and `args` or
  `response`) and is shown as bounded JSON; the key is never read from the payload. `ask_user`'s `pending` result is
  not the call's result.
- **Thinking** (#217): a thought is an artifact carrying `kagent.dev/a2a/thought`; its text replaces the previous
  thought of the same id.
- **A2UI**: a surface is an A2UI batch under `https://a2ui.org/a2a-extension/a2ui/v1.0`. A batch creates or deletes a
  surface; the chat folds batches into its surface store and shows one row per batch that creates a surface.

### Metadata keys

The `kagent.dev/a2a/*` keys stay only where the tool-call and thinking wire formats read them:

| Key | Reads |
|---|---|
| `kagent.dev/a2a/part-type` | Tool calls: `function_call`, `function_response`. |
| `kagent.dev/a2a/timeline-position` | A part's place in the transcript. |
| `kagent.dev/a2a/task-created-at` | A task's creation time. |
| `kagent.dev/a2a/usage` | Artifact token usage. |
| `kagent.dev/a2a/thought` | A thought artifact. |
| `https://kagent.dev/extensions/usage/v1` | Task token usage. |
| `https://kagent.dev/extensions/hitl/v1` | Human-in-the-loop questions. |

### Agent chat engine and models

- `A2ATurnEngine` is one agent chat and its turn engine behind the `ChatTurnEngine` seam; see A2A turn engine below.
- `A2AOpenChatsViewModel` keeps the open agent chats keyed by conversation, enforces the cap of three streaming
  chats, reconciles the agent's contexts into conversations, and forwards scene events. Its `+History` part covers the
  reconciliation of the agent's contexts into conversations and bindings. The reconciliation runs when the root comes
  up and whenever the sign-in changes, asks every saved agent's server for its contexts one after another, in the
  order the store lists them, and gives each context a local conversation and binding; an agent that cannot be asked
  contributes no contexts and its failure is logged, and no conversation is removed as a deleted session's unless
  every agent answered.
- `ChatView` opens an agent chat only for an agent the agent store holds a card for, since the card is what the
  repository is built from. A conversation bound to an agent the store no longer holds opens as a model chat.
- A chat's transcript is `AgentChatBlock`s — user and agent text, thought, a tool call and its result as one row, an
  A2UI surface row, and a notice — rebuilt by `KagentChatTranscriptBuilder` from a task's history and artifacts.
  `AgentChatCheckpoint` is the compaction checkpoint row that marks the point a transcript was compacted.
- The local mirror writes a finished turn into the conversation's messages: the user's text, the reply with its
  reasoning and tool calls and results, and token usage. A row's id names its task (see Transcript ids). A mirrored
  message carries that id in `agentSourceID` and keeps the UUID it was first written with
  (`A2ATurnEngine.chatMessageID(forAgentTranscriptID:)`, which the views use for the `ChatMessage` they build), so
  the same block maps to the same message across reloads and no agent-server id is hashed into a UUID. A tool
  row's call message carries the row id with `/call`, its result the row id. A message written before the field
  existed seeds its row by message UUID when the chat opens on the local copy alone. The mirror matches nothing of
  it when the server's transcript is next loaded, so on that first reopen every such message of the chat is
  written again under a new UUID, with the time the server gives its row or the current time; that one-time
  re-keying of older messages is accepted here (`IMPROVEMENTS.md` holds the bridge that would avoid it).
- A write that would change nothing is skipped (`persistMirror`): when the transcript gives the messages the
  conversation already holds and the binding names the same agent, context, task and card URL, no file is written,
  nothing is indexed, no metadata run starts, and `.conversationDidUpdate` is not posted. So opening an unchanged
  chat writes nothing. The store keeps times to the millisecond, so a server time within a millisecond of the
  written one is the same time, and a user message the server gives no time keeps the one it was written with. A
  chat that reopened ran no turn, so its binding keeps the task it names.

### A2A turn engine

`A2ATurnEngine` is `@MainActor`, conforms to `ChatTurnEngine`, and holds one chat's turn state: the agent, the context
its turns run in, the task of the turn under way, and the transcript rows (`AgentChatBlock`). Its parts (`A2ATurnEngine+*.swift`) cover send, stop, steer,
resume, transcript, mirror, input, turns, turn lifecycle, binding, A2A, watchdog, and history.

- **One repository.** The engine reads the server only through `A2ARepository`, given as `a2aRepository`. That is the
  only path there is: nothing injects another repository, and nothing resolves one at run time. The engine test suites
  run over an `A2ARepository` double (`ScriptedA2ARepository`) whose streams go through the real bridge.
- **Send.** A turn is one stream from `startTurn(_:)`. The first message of a new chat is sent with an empty context
  id and the server names the context; no call creates one. The chat takes that context as soon as the task-start event
  names it and writes its local conversation and binding then, so recents lists the chat from its first message, before
  the reply lands, and the recents reconcile already finds the context bound. The message id is the chat's own, so a send the server
  refuses is retried under the same id until its retry window is spent, and the draft then returns to the composer,
  ahead of what was typed meanwhile. An `unsupportedOperation` is retried too, because that is how kagent answers a
  context that is still busy; a chat that has no context yet has no earlier run, so there it fails at once. A task the
  server named took its message, so no later failure of that turn is a refusal.
- **Follow.** The stream is bridged by `agentTurnStream(from:)` and each event is folded into the rows by `apply(_:)`.
  Thinking is its own row, under the artifact's thought id (see Transcript ids), beside the reply.
  The first text of a reply or a thought shows at once, and what follows is shown together every 50 ms
  (`textFlushInterval`). A tool call or result, an A2UI batch, a question, a stop, a steer, and the end of the turn show
  the waiting text first, and a write of the local copy includes it. Everything that is not text is handled as each
  event arrives: `streamFrameCount` and `streamStatusAt` above all, which the watchdog, stop, and steer depend on.
- **Live reply.** `A2ATurnEngine.blocks` always holds the whole transcript, but text that only adds to the last row
  of a running turn is not announced through it: the row and the bottom-follow read it from the engine's
  `ChatLiveReply`, as in a model chat. A new row, a replacement that takes text back, any other event, and the end of
  the turn are announced, and hand the text so far to the transcript. The live row is a reply, or thinking nothing has
  followed yet. Work on one flush must not depend on how many rows the chat has.
- `AgentChatTranscriptBuilder` keeps the mapped rows until the blocks, the turn, or the debug details setting change. A
  reply is searched for a compaction checkpoint once, when it is done, so a checkpoint shows as an ordinary reply while
  it arrives. An `AgentChatBlockView` is skipped while it is equal to the one on screen, so everything it draws belongs
  in its comparison.
- **Stop.** `stopTurn` closes the stream and calls `cancelTask(id:)`. A turn parked on a question is stopped the same
  way. The chat is idle at once, but the next message leaves only when the server has answered the cancel
  (`waitForStoppedRun()`), since the context refuses it before that; stopping such a held message sends nothing.
  When no frame has named the task yet there is nothing to cancel, so the turn stays `cancelling` and its stream is
  followed until a frame does, for `stopNamingWait` at most. A second Stop, or the background taking the stream,
  closes it at once. A run left without a cancel is said to possibly still be running.
- **Steer.** A message sent while a turn runs replaces that turn, as in a model chat. A2A has no operation that adds a
  message to a working task, so `steer()` keeps the partial reply without a Stopped notice, cancels the task, and sends
  the draft in the same context once the cancel is answered. A turn whose task no frame has named yet has no run to
  cancel, and its message may not have left, so the draft waits in the composer until one does; a turn that ends
  first, or that the user had already stopped, sends it then. Stop takes the waiting draft back, and a turn that fails
  leaves it in the composer, as does a turn that loses its stream while the draft waits for its name. The composer shows Send while a turn runs and there is text to steer with, Stop
  otherwise. A turn that waits for an answer cannot be steered.
- **Resume.** A stream that closes while the run goes on sets `needsResume`. When the chat is next in front, or the
  app returns to the foreground, the transcript is read again and a task still running is attached to through
  `subscribeToTask(id:)`; its first frame, a snapshot, rebuilds the reply. A turn no frame ever named a task for is
  looked for by its message id in the tasks' history.
- **Watchdog.** A foreground stream silent for `streamSilenceInterval` asks `getTask(id:)`. A status newer than what
  the stream delivered means the stream is dead, so the chat catches up; a failed ask says nothing.
- **Transcript.** `loadTranscript` lists the context's tasks with artifacts and maps them with
  `KagentTurnEventMapper.entries(for:)`, which keeps thought parts out of the reply text. Returning to the chat asks
  `listTasks` for tasks dated after the newest status seen and reads the transcript again when there is one.
  `A2ATurnEngineRefreshTests` cover the saved rows during a read, offline, and a message sent meanwhile.
- **History.** The History sheet is `listTasks` with no context, grouped by context id, newest first.
- `A2ATurnEngineTextBatchTests` cover how streamed text is batched, and everything that shows it at once.
  `AgentChatLiveReplyTests` cover what a flush draws, the live row, and what is kept between two of them.
- `A2ATurnEngineStopTests` cover a message sent after a stop, a refusal as busy, and a stop before the task is named.
  `A2ATurnEngineSteerTests` cover a message that replaces a running turn, one that waits for the task's name, for a
  stop, or for the turn's end, and one Stop takes back.
- `A2ATurnEngineA2APathTests` cover send, retry, stop, reopen, attach, and the activity check over `a2aRepository`.
  Every other engine suite runs over `ScriptedA2ARepository`, which turns the events a test scripts into the task,
  artifact and status shapes the client maps them from; a path the app takes must have a case there.

### Generated clients

The feature carries no checked-in generated clients: the legacy kagent Connect clients went with the kagent server
API, and every wire shape is named by hand in `KagentTurnEventMapper` and `A2ATurnEngine`, in the app targets only.

## Tests

- `A2AAgentCardTests` cover the specification's sample card, every security scheme kind, the `security` and
  `securityRequirements` spellings, an unknown scheme, interface selection in the card's order with the binding
  compared without case and other protocol versions skipped, the endpoint derived from a card, and the card URL of a
  server address, a card address, and an invalid one.
- `A2AErrorTests` cover every JSON-RPC code, the HTTP statuses, the transport failures, cancellation, and that the
  error carries none of the server's text. `A2ATaskTests` cover the states, every kind of part in both directions,
  timestamps, and the JSON a request is sent as.
- `A2AAgentSnapshotTests` count the reads behind rendering, and cover what refreshes the snapshot and a Keychain
  read that fails.
- `A2AAgentStoreSignOutTests` sign out, remove and replace agents against a revocation endpoint that never answers,
  and cover what stays usable meanwhile, the order of overlapping changes and what the Agents pages report.
- `A2ASSEParserTests` cover events cut across chunks, every line ending, multi-line data, the fields that are
  ignored, a byte order mark, an unterminated event, a line with undecodable bytes, a line that never ends, and a
  bare `data` field. `A2ATurnEventMapperTests` cover the events of a snapshot, of each update, of a repeated
  snapshot, and of a stream that ends early.
- `A2AAPIClientTests` and `A2AAPIClientTests+Stream` run the real client path over `MockA2ATransport` to cover the
  headers and parameters of every operation, the tenant in every request, the card fetch, every error mapping, the
  typed refusal of a send, and the streams.
- `A2AClientRepositoryTests` and its `+Turn` part cover every operation in feature models, `ListTasks` paging, a
  turn streamed from the specification's own frames, stopping a turn with `cancelTask`, attaching again with
  `subscribeToTask`, and the polled path with an injected clock.
- `A2AOffMainDecodingTests` cover that a task list is decoded and mapped while the main thread is blocked.
- `ConversationTargetTests` cover the reserved A2A and server-target encodings, primary-model compatibility, and
  backup restoration; `WidgetSnapshotTests` cover widget inclusion. `SaveA2AConversationUseCaseTests` decode a
  recorded task through
  `MockA2ATransport`, `A2AFixtures`, and the real repository, then cover a context arriving after the first user
  turn. `ConversationAgentBindingTests` cover two-device binding sync and an older conversation rewrite;
  `ConversationA2ABackupTests` and the retained legacy tests cover versions 3, 2, and 1.
  `ConversationAgentTargetMigrationTests` open and reopen the kagent-shape store and prove the migration is idempotent.
- `AgentTranscriptIDTests` cover every id builder's round trip, the bare and scoped readings, and scoping a stream
  id once. `A2ATurnEngineTranscriptIDTests` cover two tasks of one context reusing an artifact id, the ids of a
  stored task's thinking, tool and A2UI rows, a snapshot landing on the rows its stream made, and the bridge before
  and after the task started. `A2ATurnEngineMirrorIdentityTests` cover the mirror's UUIDs across passes and a
  reload, and seeding rows by `agentSourceID`.
- `A2ATurnEngineUnchangedMirrorTests` reopen chats against a real store and check that an unchanged one writes no file and
  posts nothing, and that a changed one still does.
- Fixtures in `A2AFixtures` are the specification's published examples, copied as it prints them, and bodies built
  in the same shape for what the examples leave out. None was captured from a live A2A server, and none may be
  replaced by a hand-edited capture without saying so here.
