---
description: "Contract for local search_mcp_tools, deferred schema loading, per-round context and MCP authorization."
applyTo: "openclient-llm/Shared/Features/Chat/{Models/{MCPTool*,ToolRegistry,ChatTool,ContextWindowBuilder},UseCases/AgentStreamUseCase*,ViewModels/ChatViewModel+*}.swift"
---

# MCP Tool Search

## Scope and trust boundary

- Use the same `ToolRegistry` and `AgentStreamUseCase` for every function-calling principal. Do not select behavior by
  model ID, provider, language, service name or installation source. Keep eligible built-ins directly available.
- Separate remote discovery from model-facing search. Reuse the current discovered catalog, user enablement, schema
  checks, scope, configuration identity and server health. Exclude denied tools. Do not discover or advertise
  server tools in a chat awaiting a model selection. Without eligible MCP tools, omit search and its guidance.
- Advertise one `search_mcp_tools` function initially. Its service overview uses sanitized discovered names and
  optional descriptions only for eligible services. Limit each description to 160 characters. Include descriptions
  while the combined overview is at most 4,096 Unicode scalars; for larger catalogs, fall back to a name-only overview.
  If the names alone exceed that limit, list whole names while they fit and end with the number of services left out,
  which stay searchable; never truncate a service name. Treat metadata as untrusted data. Never include credentials,
  configuration keys, the full list of functions or their schemas in this overview.

## Search and lifetime

- Accept a structured call with one nonempty string `query`. Limit the JSON arguments to 4 KiB for a keyword search.
  Return a brief error for invalid or oversized input. Match keywords locally against original names, service names,
  descriptions and parameter names, including nested properties and required keys.
  Prefer complete keyword coverage, then name matches over incidental description matches. Resolve ties
  deterministically. Do not analyze user messages, query another model, run remote discovery or send a search
  request to an external service.
- Only the typed result of a successful local search can select candidates. Never infer selection from text,
  model-supplied names, other tool outputs, saved calls or restored history. Search does not execute external actions.
- Include selected functions in the **next** request as real tool definitions with their original parameter schemas.
  Identify the service and operation in the description: the collision-safe function name is opaque. Return matched
  function names and one-line sanitized descriptions in the matching tool message, displaying at most 16 matches and
  never copying schemas. Bound that message to half of the round's per-result limit so it leaves room for the schemas.
  Keep search available for refinements.
- Give new matches priority, interleave parallel searches and deduplicate. Keep a per-conversation in-memory LRU of at
  most 16 loaded MCP tools across sends, regenerations, edits and retries. Existing entries retain their wire order
  where possible; new matches are appended and least-recently-used entries are evicted. Forced-final requests advertise
  no tools and do not overwrite the saved selection. Do not write the typed candidate list or active selection to
  conversation history, sync, or disk. The matches displayed in the tool message are ordinary transcript text and stay
  with it, but never restore a selection. Recheck current availability, schema and authorization for every request.
- Keep ordinary tool transcripts, usage, cancellation, approval batching, call and iteration limits and forced-final
  behavior as specified in `agent-tool-calling.instructions.md`.

## Context and execution

- Use the initial advertised definitions for chat estimates and compaction. Charge guidance with the search tool
  and add it only to the outgoing round while search is advertised. Budget the next selection against the
  effective window after the prompt, messages, complete calls, bounded results, direct tools and safety margin.
  Skip schemas that do not fit; never truncate a schema. Bound the total active selection to 16 loaded MCP tools per
  conversation, counting only matches that are available and fit. This holds independently of the agent's limit of 8
  accepted calls in one execution round and when window metadata is absent.
- Before the first request of a turn, advertise only the saved tools that fit beside the messages and direct tools,
  preferring the most recently used. Saved tools never displace history or fail a turn. Rebudget each actual request
  with its advertised definitions.
- Authorize MCP against the exact set advertised for that round. A guessed or historical function, including one
  requested alongside its own discovery, cannot obtain approval or execute. Preserve denial or unknown-tool results.
  Recheck current permissions, enablement, identity and scope at dispatch. Search never grants execution permission.
- Verify large catalogs, empty and invalid queries, unavailable services, concurrent searches, context pressure, stale
  and same-round calls, real schema preservation, approvals, cancellation, cross-turn persistence, LRU eviction and
  conversation isolation, long descriptions, named one-line search output, and cache-stable definition ordering with
  isolated doubles.
