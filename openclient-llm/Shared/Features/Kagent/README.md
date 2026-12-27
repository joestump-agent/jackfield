# kagent agent chats

The kagent feature is the agent-chat layer of the app: the transcript rows, turn events, and view
models a chat with an agent runs on. The legacy kagent server API is gone. Agents are A2A agents the
user adds by their card, every agent turn travels through `A2ARepository` (JSON-RPC over HTTPS with
server-sent events, under `Shared/Features/A2A/`), and this feature is the plugin layer that rides
those turns. The contract is the kagent plugin layer section of `specs/a2a.instructions.md`.

The feature is compiled by the `openclient-llm` and `openclient-llm-macOS` app targets only.

## Folders

| Folder | Holds |
|---|---|
| `Models/` | The feature's value types: `KagentAgentSummary`, `KagentSessionSummary` and its lifecycle states, `KagentChatBlock` rows, `KagentTurnEvent` and `KagentTurnState`, `KagentTranscript`, `KagentError`, questions, A2UI batches, and the chat checkpoint row. |
| `Repositories/` | `KagentRepository`, the compatibility seam, `UnavailableKagentRepository`, its default, and `KagentTurnEventMapper`, which names the wire shapes of the kagent extensions. |
| `Services/` | `KagentConnectivityManager`, which reports the system wakes and network-path changes the scene phase stays silent on. |
| `ViewModels/` | `KagentChatViewModel` and `KagentOpenChatsViewModel`, each split into `Type+Concern.swift` parts. |
| `Views/Chat/` | The chat's pieces: the session adapter, feed, block and checkpoint views, composer, A2UI surface view, and previews. |

## The repository seam

`KagentRepository` is the narrow compatibility seam for the agent-chat code that issue #192 has not
renamed yet. It covers one turn in progress (`KagentTurnStream`), the session's transcript, its
sessions, and stopping and subscribing to a run. The live path builds an `A2ARepository` per saved
agent card; `KagentChatViewModel` takes one as `a2aRepository` and reads its session's turns through
it.

`UnavailableKagentRepository` is the default for both view models, used when no live repository is
configured. Its reads answer empty, so a chat without a repository shows an empty transcript instead
of failing, and the launch reconciliation of the open chats is a silent no-op. Its operations throw
`KagentError.unavailable`, which is the honest answer when nothing stands behind them.

## Turn events and the bridge

- `KagentTurnEvent` is the event shape the chat's view models consume: `taskStarted`,
  `stateChanged`, `textAppended`, `textReplaced`, `thoughtAppended`, `thoughtReplaced`, `toolCall`,
  `toolResult`, `a2ui`, `questionAsked`, `usageReported`, `statusTimestamp`, `finished`, and
  `failed`.
- `kagentTurnStream(from:)` bridges an `A2ATurnStream` to a `KagentTurnStream`, and
  `kagentEvents(from:)` maps each `A2ATurnEvent` to the `KagentTurnEvent`s it carries.
- `KagentTurnEventMapper` maps the A2A feature models to turn events and transcript entries. It is
  the one place that names the wire shapes of the kagent extensions: the `kagent.dev/a2a/*`
  metadata keys and the `https://kagent.dev/extensions/*` namespaces. Every agent-authored string is
  carried as data.

The plugins riding the turns are human-in-the-loop questions (`ask_user`), token usage, tool calls
and their results, thinking, and A2UI surfaces. The spec's plugin section names each wire format.

## The view models

- `KagentChatViewModel` is one agent chat. It sends a turn, follows its stream, folds the events
  into `KagentChatBlock` rows, mirrors a finished turn into the local `Conversation`, answers
  parked questions, and catches up with a run whose stream closed. Its parts cover send, resume,
  transcript, mirror, A2A, binding, history, stream, questions, sessions, and lifecycle.
- `KagentOpenChatsViewModel` owns the agent chats that are open across the app: one chat per
  conversation and per A2A context, the cap of three streaming chats, the activity a chat-list row
  reads, and the reconciliation that gives every session the server holds a local conversation. Its
  `+History` part covers that reconciliation.
- A chat left in the background, or caught by a wake or a network handoff the scene never reported,
  re-attaches to the run still going on the server; the subscription's first frame, a snapshot of
  the task, rebuilds the reply. A stream that goes quiet while its turn streams in the foreground is
  watched by a silence beat that asks the server about the task and re-attaches when the run moved
  on.

## The views

`ChatView` renders agent chats through `KagentChatSession`, the adapter that gives an agent chat the
same shape as a model chat: transcript, composer, questions, and share. The composer is the kagent
chat's own text entry with Send and Stop. The feed folds consecutive tool rows into groups, and a
batch of A2UI messages shows as one surface row built from the chat's surface store.