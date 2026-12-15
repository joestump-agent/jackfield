---
description: "Contract for the kagent backend: feature layout, OIDC sign-in, the gRPC-Web API, A2A streaming, and remote-first sessions."
applyTo: "openclient-llm/Shared/Features/Kagent/**, openclient-llm/Shared/Core/Managers/SettingsManager+Kagent.swift"
---

# kagent

Jackfield talks to a user-configured [kagent](https://kagent.dev/docs/kagent/latest/) server as a second-class backend beside the LiteLLM server. This spec
is the contract for that integration. Read it with `architecture.instructions.md`, `security.instructions.md`,
`concurrency.instructions.md`, and `testing.instructions.md`.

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

- The feature lives in `openclient-llm/Shared/Features/Kagent/`. Create only the folders it needs: `Generated/`,
  `Models/`, `Repositories/`, `UseCases/`, `ViewModels/`, and `Views/`.
- `KagentAuthManager`, `KagentAPIClient`, and `KagentRepository` belong to this feature, not to `Core/`. Promote a piece
  to `Core/` only when a second feature owns it.
- Protobuf and Connect sources generated from the kagent protos are checked in under
  `openclient-llm/Shared/Features/Kagent/Generated/`. They have target membership in the `openclient-llm` and
  `openclient-llm-macOS` app targets only. `ShareExtension`, the widget extensions, and `WidgetsShared/` never compile
  them.
- Do not hand-edit generated files and do not add the repository header to them. Keep the generator's output as
  produced so that the folder can be regenerated deterministically.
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
  a valid access token, which it obtains from `KagentAuthManager`.
- `KagentAuthManager` owns OpenID Connect sign-in, token storage, refresh, and sign-out. It follows the shape of
  `MCPOAuthManager`: a `@MainActor` class that injects `SettingsManagerProtocol` and `KeychainManagerProtocol`, presents
  the authorization request through `AppAuth`, and shares one in-flight refresh so a rotating refresh token is used once.
  It must not reuse the MCP per-server credential records or the `jackfield://oauth-callback` flow state.
- `KagentRepository` adapts generated message types to feature models and is the only type that imports them outside
  `Generated/`. Expose it through a protocol so UseCases and ViewModels can be tested with doubles.
- `SettingsManager` gains a kagent extension (`SettingsManager+Kagent.swift`) for the non-sensitive server URL and token
  expiry metadata, alongside the existing `SettingsManager+PersonalMCP.swift`. The access and refresh tokens go through
  new `KeychainManagerProtocol` methods in the kagent namespace; they never go through `SettingsManager` values, logs,
  or `UserDefaults`.

## Authentication

- kagent decodes the bearer token but does not verify it (`trusted-proxy`). The app must therefore obtain a real access
  token from Pocket ID, the provider in front of kagent. A self-signed or made-up token is a bug, not a shortcut.
- Sign in with OpenID Connect through the existing `appauth-ios` dependency using the authorization-code flow with
  PKCE and a public client. Discover the provider's endpoints from the issuer's OpenID Connect metadata rather than
  hardcoding them.
- Store the access token, the refresh token, and the client registration in the Keychain under the kagent namespace, with
  the accessibility `KeychainManager` applies to every record (`AfterFirstUnlock`), as it does for MCP credentials.
  `deleteAll()` and Reset App Data must remove them.
- Refresh proactively before expiry and on one rejected access token. An offline device keeps its credentials; only an
  explicit rejection by the provider invalidates the grant and returns the user to the signed-out state.
- Bind credentials to the origin they were issued for. Changing the kagent server URL signs the user out, and an access
  token is never sent to a base URL with a different scheme, host, or port. Requests carrying the token do not follow
  cross-origin redirects.
- Sign-out removes the tokens, the client registration, the expiry metadata, and any in-memory account state.

## Wire Contract

- Build each call as `<base>/api/kagent.api.v1.<Service>/<Method>` with the access token as `authorization: Bearer
  <token>` call metadata. The token travels as metadata, never as a query parameter or a header added outside
  `KagentAPIClient`.
- Normalize the configured base URL once: trim whitespace, require an `http` or `https` scheme and a host, and remove a
  trailing slash or a pasted `/api` suffix before appending `/api/`.
- Services in scope for the MVP, with the purpose of each:

| Service | Used for |
|---|---|
| `kagent.api.v1.SystemService` | `GetCurrentUser`: resolve the signed-in principal and verify the configuration. |
| `kagent.api.v1.AgentService` | `ListAgents`, `GetAgent`, and `CreateAgent` for the create-an-agent form. |
| `kagent.api.v1.SessionService` | `CreateSession`, `ListSessions`, `GetSession`, and `DeleteSession`: the conversations the principal has with an agent. |
| `A2AService` (`proto/a2a.proto`, package `lf.a2a.v1`) | `SendStreamingMessage` for a turn, `CancelTask` to stop it, `SubscribeToTask` and `GetTask` to reattach to a running or finished one. |

- `AgentTemplateService`, `HarnessService`, `ModelService`, `ToolService`, and `EgressPolicyService` are not written by the
  MVP. Read-only calls that a form needs, such as `ModelService` for the model picker, are in scope only when the form
  cannot work without them.
- Out of scope until a later issue: teams and multi-agent orchestration, human-in-the-loop approvals, scheduled runs,
  session shares, sandboxes, and checkpoints.
- Map transport status codes to the typed kagent error before anything reaches a ViewModel: unauthenticated and
  permission-denied mean sign in again, not found and failed-precondition are per-resource, unavailable and deadline
  exceeded are retryable. User-facing messages are localized and never include server payloads.

## Streaming Turns

- A turn is one `SendStreamingMessage`, a server-streaming call that returns incremental updates. Cancel through
  `CancelTask`, which stops the server-side run; closing the socket alone is not a cancel. Reattach to a session with
  `SubscribeToTask` while its task is still running and `GetTask` for its latest state.
- Surface token deltas as they arrive, keep partial output when a stream fails, and make resume reload the session's
  events instead of replaying the user's last message.
- Render streamed text as data under the rules in `security.instructions.md`. Tool results and agent-authored content are
  untrusted and cannot change app permissions.

## Relationship To Local Conversations

- kagent conversations are remote-first for the MVP. Their content lives on the kagent server and is owned by the
  signed-in principal.
- The app writes nothing from a kagent session into the local `Conversation` store: not through `ConversationRepository`
  or `ConversationStorage`, and not into drafts, folders, tags, attachments, backups, or widgets and Spotlight snapshots.
  A kagent session therefore has no local `Conversation` and no local model selection.
- `CloudSyncManager` does not sync kagent sessions through iCloud. A later issue decides on a local-history model with
  its own sync design; until then, changing the sync setting has no effect on kagent.
- Keep the visible transcript in memory in the ViewModel. Reopening a session reloads it from the server, and sign-out or
  a server change discards it. Do not add a cache without updating this spec.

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

- Test `KagentAuthManager`, `KagentAPIClient`, and `KagentRepository` against injected doubles under
  `openclient-llm-test/Features/Kagent/`. Never contact the real deployment from tests.
- Cover token refresh races, rejection versus offline, origin binding, URL normalization, error mapping, cancellation,
  and that a kagent session produces no local `Conversation` and no sync request.

## Open Questions

Constraints to confirm against the compatibility target while implementing #82 to #87. Record the confirmed answer
here in the same change.

- The exact RPC names and message fields of `SystemService`, `AgentService`, and `SessionService` in use, and the
  request that creates a declarative agent. Read them from the protos; the table above lists services, not methods.
- How A2A streaming is carried: a server-streaming gRPC-Web RPC, and whether Connect-Swift can consume it or the stream
  needs a dedicated `URLSession` client at the `KagentAPIClient` boundary. Also the exact cancel and resume calls.
- Whether Pocket ID on the reference deployment supports dynamic client registration, as `MCPOAuthManager` requires,
  or the app ships with a static public client ID and secret-free client. Also the scopes to request.
- The redirect URI for kagent sign-in, which must be distinct from the MCP callback so that a response cannot complete
  the wrong flow, and the URL-scheme routing change it needs in both apps.
- Whether the reference deployment accepts the client's bearer token on every service, including the resource-writing
  ones, so that the app can warn rather than fail opaquely.
- Whether any read-only `Model` or `Tool` calls are needed for the create-an-agent form.
