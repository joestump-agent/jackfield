# Improvements

This file tracks optional follow-up work that is not part of the current project contract. Specifications must describe
supported behavior and invariants, not pending improvements.

## Networking

- Give kagent stream requests the same cross-origin redirect refusal that `KagentHTTPClient` applies to unary calls;
  `URLSessionHTTPClient.stream` exposes no redirect delegate. An A2A turn's stream (agent chat) is therefore the one
  kagent request that may follow a redirect while it carries the bearer token.

- Refresh the kagent access token and retry a stream answered as unauthenticated, as `KagentAuthInterceptor` does for
  unary calls; today an expired token ends an agent chat turn with a sign-in notice.

## Kagent

- Confirm against the reference deployment that its Pocket ID client accepts `jackfield://kagent-oauth-callback` and
  which host serves the issuer when the issuer field is left empty.

- Confirm against the reference deployment whether the gRPC A2A handler requires the `a2a-version: 1.0` header the
  client sends and whether it accepts a gzip-compressed request body; the client sends the header and never compresses.

- Confirm whether the reference deployment accepts the bearer token on every service, including the resource-writing
  ones, so that the app can warn rather than fail opaquely.

- Reattach to a running turn with A2A `SubscribeToTask` after a dropped stream, and retry a failed turn, instead of
  keeping the partial reply and asking for a new message.

- Show the parts of a turn the chat drops today: files (`raw` and URL parts) and the structured output of an agent
  with an output schema.

- Answer an agent that parks `input-required` or `auth-required` (questions and tool approvals) instead of telling the
  user to start a new chat.

- Redact or remove the short undecodable SSE payload preview currently emitted by `ChatRepository` debug logging.

## Skills

- Repository import publishes through `POST /skill-hub/skills/upload`, so the entries it creates record no
  `import_source` and LiteLLM cannot refresh them from the repository. For GitHub and GitLab repositories the proxy can
  reach, consider `POST /skill-hub/skills/import` with `path` for each picked folder instead.
- Offer to install the skills a repository import published, instead of opening each Skill Hub entry to install it.
