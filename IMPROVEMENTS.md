# Improvements

This file tracks optional follow-up work that is not part of the current project contract. Specifications must describe
supported behavior and invariants, not pending improvements.

## Networking

- Give kagent stream requests the same cross-origin redirect refusal that `KagentHTTPClient` applies to unary calls;
  `URLSessionHTTPClient.stream` exposes no redirect delegate.

- Redact or remove the short undecodable SSE payload preview currently emitted by `ChatRepository` debug logging.
