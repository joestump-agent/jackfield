# Improvements

This file tracks optional follow-up work that is not part of the current project contract. Specifications must describe
supported behavior and invariants, not pending improvements.

## Networking

- Give kagent stream requests the same cross-origin redirect refusal that `KagentHTTPClient` applies to unary calls;
  `URLSessionHTTPClient.stream` exposes no redirect delegate. An A2A turn's stream (agent chat) is therefore the one
  kagent request that may follow a redirect while it carries the bearer token.

- Refresh the kagent access token and retry a stream answered as unauthenticated, as `KagentAuthInterceptor` does for
  unary calls; today an expired token ends an agent chat turn with a sign-in notice.

- Redact or remove the short undecodable SSE payload preview currently emitted by `ChatRepository` debug logging.
