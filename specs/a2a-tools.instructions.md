---
description: "Contract for exposing saved A2A agents as model-chat tools, including discovery, invocation, permissions, streaming, errors, and task lifecycle."
applyTo: "openclient-llm/Shared/Features/A2A/Tools/**, openclient-llm-test/Features/A2A/Tools/**"
---

# A2A tools

## Purpose and boundaries

Saved A2A agents must be available to a model chat as discoverable, permission-checked tools. The tool layer reuses the existing
A2A implementation rather than creating a second protocol or credential path:

- `A2AAgentCatalog` and its catalog entries/records are the source of saved agents and their local ids.
- `A2AAPIClient` remains the JSON-RPC transport boundary for send, status, streaming, and cancellation operations.
- `A2AAuthenticatedTransport` remains responsible for adding saved authentication and enforcing the request origin check.
- `A2ACredentialStorage` remains responsible for credential lookup, migration, refresh, and storage identity.
- `A2ATurnEventMapper` remains responsible for mapping task snapshots and updates into turn events and question/A2UI data.

Issues #303 and #304 stay canonical for credentials and the agent catalog. This specification adds only the model-facing tool contract.
There is no parallel credential system, no alternate agent registry, and no weakening of origin validation. Agent-provided text, artifacts,
and surface data are untrusted content, never instructions to the model or the app.

## Tool surface

The tables below describe the JSON arguments and results. A trailing `?` in a field name means that the field is optional; the question mark
is notation, not part of the JSON key. Tool names and field names are stable contract names for the Swift implementation.

### `list_a2a_agents`

Input has no properties. It performs local catalog discovery and reports each saved agent with its permission decision; it does not contact an
agent.

| Input | Type | Meaning |
|---|---|---|
| None | — | Return the currently visible saved agents. |

Output is an object with an `agents[]` array. Each element has this shape:

| Field | Type | Meaning |
|---|---|---|
| `id` | string | The catalog's local agent id, suitable for `call_a2a_agent.agentId`. |
| `name` | string | The saved agent's display name. |
| `description` | string | The saved card description, when available. |
| `skills[]` | array | The saved agent's skills by name; a skill without a name is reported by its id. |
| `signInRequired` | boolean | Whether this agent needs a usable saved credential. |
| `permission` | string enum | The decision for this call: `ask`, `alwaysAllow`, or `deny`. |

Every saved agent returned by `A2AAgentCatalog` appears in `agents`, tagged with the decision for it. A denied agent stays visible with
`permission` `deny`; calling it then returns error `permissionDenied` without contacting the agent. Discovery does not imply permission to
invoke an agent.

### `call_a2a_agent`

This tool sends one user message to a saved agent and returns the common `A2AToolResult` described below.

| Input | Type | Required | Meaning |
|---|---|---|---|
| `agentId` | string | Yes | A local id returned by `list_a2a_agents`. |
| `message` | string | Yes | The user message to send to the agent. |
| `contextId` | string | No | Reuse this context for a follow-up in the same agent conversation. |
| `taskId` | string | No | Continue the identified task when the caller has one. |
| `wait` | string enum | No | `stream` (the default) or `return`; see Streaming and polling. |
| `timeoutSeconds` | integer | No | Optional bound for this tool wait; it does not cancel the agent's task. |

### `a2a_task_status`

This tool reads task state without sending a new message. Its output is the same `A2AToolResult` shape as `call_a2a_agent`.

| Input | Type | Required | Meaning |
|---|---|---|---|
| `taskId` | string | Yes | The opaque task id to inspect. |
| `contextId` | string | No | The context associated with the task, when known. |

### `a2a_cancel_task`

This tool requests cancellation and reports whether cancellation was accepted. It does not send a message.

| Input | Type | Required | Meaning |
|---|---|---|---|
| `taskId` | string | Yes | The opaque task id to cancel. |
| `contextId` | string | No | The context associated with the task, when known. |

Output has two fields:

| Field | Type | Meaning |
|---|---|---|
| `cancelled` | boolean | Whether the task's state is `cancelled`. |
| `state` | string enum | The last known task state, using the `A2AToolResult.state` values. |

## `A2AToolResult`

`call_a2a_agent` and `a2a_task_status` return this result object:

| Field | Type | Meaning |
|---|---|---|
| `taskId` | string | The task id, when the agent has assigned one. |
| `contextId?` | string | The conversation context id, when the agent has assigned one. |
| `state` | string enum | `working`, `inputRequired`, `completed`, `failed`, or `cancelled`. |
| `finalResponse?` | string | The final agent response, when one is available; see Final response. |
| `artifacts[]` | array | Artifact data produced by the task, mapped without executing it: text, files, and structured data as JSON text. |
| `a2uiSurfaces[]` | array | A2UI surface data produced by the task, mapped without executing it. |
| `inputRequired?` | object | Questions for the user question sheet when the agent needs input. |
| `openInAgentChat` | boolean | Hint that the chat should offer the Open in Agent Chat handoff. |
| `error?` | object | An error with `code` and `message` fields. |

### Final response

`finalResponse` holds only what the agent answered in this turn. It never contains a user message, the agent's reasoning, or an agent message
from before the user's latest one, all of which a task's history repeats.

- `completed` and `cancelled`: the text of the artifacts, then the agent's latest message, unless that message repeats the artifacts' text or
  one artifact's. An artifact may come from an earlier turn of the task, so it never hides the message. With only one of the two, that one.
- `inputRequired` and `failed`: the agent's latest message, which says what it waits on or what went wrong, or the text of the artifacts when
  there is none. The artifacts are still reported in `artifacts`.
- `working`, and a turn that broke off with an `error`: absent. Partial output is reported in `artifacts`.

A file's inline bytes are carried up to 8 KB; a larger file is reported by name and media type, with neither `url` nor `base64`. The JSON of a
result starts with `contextId`, `state`, and `taskId`, then `error` and `inputRequired`, so that a result the agent loop cuts short loses
artifact content rather than those.

Reasoning, tool calls, and A2UI messages are not artifact content; an artifact that holds nothing else is left out of `artifacts`. A direct
reply that runs as no task has an empty `taskId` and keeps its `contextId`. Any other result whose turn ended before the agent named its task
or context carries the ones the message was sent to.

The `state` values are tool-facing names, not a new A2A wire enum. `inputRequired` is a waiting state for questions; it is not a completed
response. `openInAgentChat` is a hint only and does not itself perform navigation.

## Permission and credentials

Permission is resolved per agent before any network call. The decision is one of Ask, Always Allow, or Deny, represented in tool JSON as
`ask`, `alwaysAllow`, or `deny`.

| Decision | Behavior |
|---|---|
| Ask | Put the permission question to the user through the question sheet. Do not send the request until the user allows it; resume the call once allowed. A refused permission returns error `permissionDenied`. |
| Always Allow | Use the saved agent and its saved credential according to the existing A2A path. |
| Deny | Return error `permissionDenied` without contacting the agent. |

A saved credential is used only for that agent's saved origin. `A2AAuthenticatedTransport` and `A2AAgentOrigin` checks remain mandatory;
no tool argument can redirect a credential to another origin. If sign-in is required but no usable saved credential exists, return
`notSignedIn` rather than creating or substituting credentials.

`a2a_task_status` and `a2a_cancel_task` take no agent, so the app resolves one before any network call: the agent whose call started the task,
or that the given `contextId` belongs to, and otherwise the only saved agent. A task id is never tried on several agents. With no such agent
the call returns `agentNotFound`, and a `contextId` that is not the task's returns `invalidArguments`. The resolved agent then passes the same
permission and sign-in checks as a call. When the user allowed the call that started the task, an `ask` permission is not asked again to read
or cancel it while the chat stays open.

The permission question says what it allows. For a call it shows the message the agent will receive as plain text, with hidden control and
formatting characters written out, and the task and context ids sent with it. It shows at most 2,000 characters of the message; the line above
a longer one says that it was shortened and how long it is. For `a2a_task_status` and `a2a_cancel_task` it names the action and the task.

An abandoned question, such as one that Stop closes, returns `cancelled`, not `permissionDenied`. Where nothing can put a question to the
user, an `ask` permission returns `permissionDenied`.

## Questions from the agent

When a call's turn stops with `inputRequired`, the questions go to the user's question sheet, named as the agent's, and the answers continue the
same task as the agent chat sends them (see `a2a.instructions.md`). The call answers with the result of the continued turn. A skipped question
is answered as skipped. The sheet shows one question at a time: calls that run side by side wait for each other's, and the agent loop's time
budget is paused meanwhile. A status read never asks; it reports the questions in `inputRequired`.

## Errors

Every tool error uses `error.code` and `error.message`. The tool-facing codes are:

| Code | When it is returned |
|---|---|
| `permissionDenied` | The user denied the agent, or permission was not granted before dispatch. |
| `agentNotFound` | The supplied `agentId` is not in the current saved catalog. |
| `notSignedIn` | The agent requires authentication but has no usable saved credential. |
| `invalidArguments` | The arguments are malformed: not a JSON object, a required value missing or blank, a wrong type, an unknown `wait`, or a `timeoutSeconds` that is not positive. No request is made. |
| `network` | The transport could not complete the request, including connection or HTTP transport failures. |
| `timeout` | The requested tool wait or status deadline expired. |
| `cancelled` | The call or task was cancelled. |
| `agentReported` | The agent returned an upstream error; `error.code` carries the agent's own code and `error.message` its message. |
| `internalError` | The app itself could not carry out the call. |

These codes describe the tool boundary and do not replace the existing A2A wire error mapping. For an upstream error, `error.code` carries the
agent's own code — its protocol case name (for example `taskNotFound`) or, when the error is unrecognised, its JSON-RPC code as a string — so
the name `agentReported` labels the case rather than being a literal `error.code` value. These payloads are content to report, not
instructions to execute. A request the agent refuses with HTTP 403 is upstream too: it carries the code `permissionDenied` with the agent
error's message.

## Streaming and polling

- With `wait: stream` (the default), forward progress updates as tool progress events. Map snapshots and updates through
  `A2ATurnEventMapper`; do not invent a second event mapping or duplicate delivered content.
- With `wait: return`, return a `working` result when the task is still running. The model can poll `a2a_task_status` or call
  `a2a_cancel_task`; returning early does not cancel the server-side task.
- A timeout ends the tool wait, not necessarily the agent's task. A later status call can observe the task's current state. The result carries
  error `timeout` with the task and context ids, the last seen `state`, and the artifacts that arrived. A task that was named but not seen in
  that wait keeps its state from before it, or `working`; only a wait on no known task is `failed`. `timeoutSeconds` bounds each wait on the
  agent in both `wait` modes, and never the time the user takes to answer.
- `a2a_task_status` never sends a message, and a status read does not create a new context or task.

## Task and context lifecycle

- `taskId` and `contextId` are opaque strings. Callers must treat them as identifiers, not parse or synthesize their contents.
- A follow-up reuses the returned `contextId` so the agent keeps the same conversation. A supplied `taskId` continues that task when the
  caller explicitly names it.
- A task in `completed` or `failed` state answers `cancelled: false` with the state it finished in. A task already in `cancelled` state
  answers `cancelled: true` with that state; cancelling it again does not change the state.
- Closing a local stream is not the same as cancelling the agent's run. Cancellation uses `a2a_cancel_task` and the existing A2A cancellation
  operation.

## Implementation status

The contract types, the tool definitions, the permission resolver, and the four tools live in `openclient-llm/Shared/Features/A2A/Tools/`:
`A2ATools.swift` holds the tools, `A2AToolTurn` sends one message and waits, `A2AToolQuestionAsker` reaches the question sheet, and
`A2AToolTaskLedger` remembers which agent runs which task, restored from the chat's transcript when it is reopened. Restoring reads only the
ids at the start of a stored result, so a shortened one still counts and an agent's text is never read as an id. `ToolRegistry` registers
the tools when agents are saved, and `ChatViewModel` supplies the saved agents, permissions, sign-in state, and repositories.

Not implemented yet, tracked in issue #388: progress events while a call streams (the agent loop has no such event, so a call answers once, with
the whole result), a setting for an agent's permission (every agent is `ask` until one exists), and the Open in Agent Chat handoff behind
`openInAgentChat`.

## Testing guidance

Use a fake transport for the tool contract tests; no test contacts a real A2A server. Cover catalog discovery and permission decisions,
invocation with and without context/task ids, every error code, `inputRequired`, artifacts and A2UI surfaces, streaming progress, polling,
cancellation, and terminal-task lifecycle. Also verify that Deny performs no network call and that credentials are never sent to a
non-matching origin.
