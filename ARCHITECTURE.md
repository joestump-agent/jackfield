# Architecture

Jackfield follows **MVVM + UseCase + Repository + Manager** with Swift strict concurrency and `async/await`.

```
View → ViewModel → UseCase → Repository → APIClient / LocalStorage
          │            │          │
          └────────────┴──────────→ Manager (transversal services)
```

## Project Structure

```text
openclient-llm/                    # iOS/iPadOS app and shared app code
├── App/
├── Shared/                        # Both app targets
│   ├── Features/
│   │   ├── A2UI/
│   │   │   ├── Models/
│   │   │   ├── Repositories/
│   │   │   ├── ViewModels/
│   │   │   └── Views/
│   │   ├── AudioTranscription/
│   │   │   ├── Models/
│   │   │   ├── Repositories/
│   │   │   └── UseCases/
│   │   ├── Chat/
│   │   │   ├── Models/
│   │   │   ├── Repositories/
│   │   │   ├── Tools/
│   │   │   ├── UseCases/
│   │   │   ├── ViewModels/
│   │   │   └── Views/
│   │   ├── Home/
│   │   │   ├── UseCases/
│   │   │   ├── ViewModels/
│   │   │   └── Views/
│   │   ├── A2A/
│   │   │   ├── Models/
│   │   │   ├── Repositories/
│   │   │   ├── Services/
│   │   │   ├── UseCases/
│   │   │   ├── ViewModels/
│   │   │   └── Views/
│   │   ├── ImageGeneration/
│   │   │   ├── Models/
│   │   │   ├── Repositories/
│   │   │   └── UseCases/
│   │   ├── Kagent/                  # kagent extension wire formats riding A2A turns (HITL questions, usage, tool calls, thinking)
│   │   │   ├── Models/
│   │   │   └── Repositories/
│   │   ├── Launch/
│   │   │   ├── Models/
│   │   │   ├── UseCases/
│   │   │   ├── ViewModels/
│   │   │   └── Views/
│   │   ├── Models/
│   │   │   ├── Models/
│   │   │   ├── Repositories/
│   │   │   ├── UseCases/
│   │   │   ├── ViewModels/
│   │   │   └── Views/
│   │   ├── Onboarding/
│   │   │   ├── Models/
│   │   │   ├── Repositories/
│   │   │   ├── UseCases/
│   │   │   ├── ViewModels/
│   │   │   └── Views/
│   │   ├── PromptTemplates/
│   │   │   ├── Models/
│   │   │   ├── Repositories/
│   │   │   ├── UseCases/
│   │   │   ├── ViewModels/
│   │   │   └── Views/
│   │   ├── Settings/
│   │   │   ├── Models/
│   │   │   ├── UseCases/
│   │   │   ├── ViewModels/
│   │   │   └── Views/
│   │   ├── Shortcuts/             # AppIntents and AppShortcutsProvider
│   │   └── TextToSpeech/
│   │       ├── Models/
│   │       ├── Repositories/
│   │       └── UseCases/
│   ├── Core/
│   │   ├── Extensions/
│   │   │   ├── Foundation/
│   │   │   └── SwiftUI/
│   │   ├── Managers/              # Settings, sync, device models, routing and SDKs
│   │   ├── Models/                # App-side share payload and other core models
│   │   ├── Networking/
│   │   │   └── Models/
│   │   ├── Performance/           # Signposts, work counters and the seeded library
│   │   ├── Tips/
│   │   ├── Utils/
│   │   └── Views/
│   └── Resources/                 # Shared assets, localization, A2UI samples and app privacy manifest
└── Resources/

openclient-llm-macOS/              # macOS target
├── App/
├── Views/
└── Resources/

ShareExtension/                    # iOS/iPadOS Share Extension
├── App/
│   └── Models/                    # Extension-side transfer payload and store
└── Resources/

WidgetsShared/                     # Shared by both WidgetKit extension targets
├── App/
│   ├── Controls/                  # New Chat control and intent
│   ├── Intents/                   # Tagged conversations configuration
│   ├── Models/                    # App Group stores and snapshots shared with both apps
│   └── Widgets/                   # Providers and views
└── Resources/

WidgetsExtension-iOS/              # Native iOS/iPadOS WidgetKit extension
└── Resources/                     # Info.plist and Data Protection/App Group entitlements

WidgetsExtension-macOS/            # Native macOS WidgetKit extension
└── Resources/                     # Info.plist and App Group entitlements

openclient-llm-test/               # iOS-hosted unit tests
├── Core/
│   ├── Managers/
│   ├── Models/
│   ├── Networking/
│   ├── Performance/
│   ├── Tips/
│   └── Utils/
├── Features/
│   ├── Chat/
│   │   └── Tools/
│   ├── Home/
│   ├── ImageGeneration/
│   ├── Launch/
│   ├── Models/
│   ├── Onboarding/
│   ├── PromptTemplates/
│   ├── Settings/
│   └── TextToSpeech/
│       └── Models/
├── Mocks/                         # Reusable protocol-backed test doubles
└── Support/                       # Shared test harnesses and infrastructure

website/                           # Docusaurus site, published with GitHub Pages
├── docs/                          # User guides
├── scripts/                       # Checks for the built site
└── src/                           # Home page and theme

docs/                              # Privacy policy, terms and shared assets, copied into the site as is
├── assets/
├── css/
└── legal/                         # Translated pages that the app opens
```

The Xcode project contains six native targets: `openclient-llm`, `openclient-llm-macOS`,
`openclient-llm-test`, `ShareExtension`, `WidgetsExtension-iOS`, and `WidgetsExtension-macOS`.

## Layer Responsibilities

| Layer | Responsibility |
|---|---|
| **View** | SwiftUI views. Observes ViewModel state, sends events. No business logic. |
| **ViewModel** | `@Observable @MainActor`. Receives events through `send(_:)`; coordinates UseCases and selected Managers. Most expose a State enum; Home exposes focused observable routing properties. |
| **UseCase** | Single business operation. Calls Repositories and Managers. |
| **Repository** | Adapts server APIs and local storage to feature protocols. |
| **Manager** | Transversal storage, device, sync, routing, and SDK coordination used where needed across layers. |
| **APIClient** | Sends requests and streams responses from the configured LiteLLM/OpenAI-compatible server using `URLSession`. |

`SettingsManager` exposes preferences from `UserDefaults` and delegates server configuration, credentials and the
MCP authorization scope to `KeychainManager`. `DirectMCPRepository` connects directly to personal MCP servers
and sends each one only the credentials saved for it.

## Platform Strategy

- **`Shared/`** — Business logic, models, networking, ViewModels, UseCases, Repositories, Managers, and most views. Referenced by both app targets.
- **`openclient-llm/`** (outside Shared) — iOS/iPadOS app entry point, app and scene delegates, and platform resources.
- **`openclient-llm-macOS/`** — macOS-specific views, app entry point, macOS resources. No shared logic duplicated here.
- **`MACOS_DMG`** — The GitHub workflow builds the same macOS target for direct distribution. It
  skips App Store reviews and turns the App Sandbox off for the app, so that build alone offers the
  desktop coding tools; the widget extension stays sandboxed.
- **`ShareExtension/`** — The extension and app maintain compatible `ShareExtensionItem` and `ShareExtensionStore`
  types independently. They exchange JSON and attachments through `group.wtf.stump.jackfield.shared`; the extension
  does not link `Shared/`.
- **`WidgetsShared/`** — Seven widgets and a New Chat control compiled into the native iOS/iPadOS and macOS widget
  extensions. The widget UI does not link the shared feature layer; both extensions read snapshots from the App Group and
  navigate through `jackfield://` deep links. OpenClient can be installed alongside, so do not register its scheme.
  `AppGroupStore`, `WidgetConversation`, and `WidgetControlStore` also compile
  into both apps. The widget extensions also use the apps' shared string catalog.
- **`WidgetsExtension-iOS/` / `WidgetsExtension-macOS/`** — Platform-owned plists and entitlements. Only the iOS extension
  enables complete Data Protection so sensitive widgets are hidden while the device is locked.
- **`#if os(iOS)` / `#if os(macOS)`** — Used inside shared views for platform-specific UI variations.
- **`website/`** — The public website. It is separate from the Xcode project, and its Node packages never reach the apps.
  It reads `docs/`, `LiteLLM.md`, `Ollama.md`, `assets/branding/` and the app icon previews instead of copying them.
- The app has one root on iOS, iPadOS and macOS: the chat. There is no tab bar and no Mac sidebar of destinations. The
  shared `HomeView` owns the root, the scene-owned conversation list ViewModel, the open agent chats and the model chat
  on the root (`ModelChatOwner`), and presents everything else in the drawer, `ChatDrawerView`: at compact width a panel
  that slides over the chat, at regular width and on macOS the `NavigationSplitView` sidebar. The compact drawer and its
  edge swipe are iOS-only, behind `#if os(iOS)` in the shared `CompactDrawerLayout`.

The iOS and macOS app targets set `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`. The test and extension targets do not;
tests that access app-isolated types declare `@MainActor` explicitly.

## Model Discovery

- **Server models** — `FetchModelsUseCase` loads and enriches the configured server's catalog. Both **Local**
  (such as Ollama) and **Cloud** entries use the server transport.

Legacy `openclient:device:` model IDs from earlier builds resolve like any unknown ID: the preferred model
first, then catalog order. Models downloaded by earlier builds are removed from disk at launch.

## A2A Agent Integration

Beside the LiteLLM server, the app connects to agents using the [A2A specification 1.0.0](https://a2a-protocol.org/v1.0.0/specification).
Agents are added by Agent Card URL or server address. `A2AAgentStore` saves agent cards in `SettingsManager`, while
credentials (API key, Bearer token, or OpenID Connect with PKCE via `A2AAgentOIDCAuthManager`) are stored per agent
in `KeychainManager`. `A2ARepository` goes through `A2AAPIClient` (`Shared/Features/A2A/`), which sends JSON-RPC 2.0
over HTTPS and streams Server-Sent Events (SSE).

An agent chat is a local `Conversation` bound to an A2A context by a `ConversationAgentBinding` (using reserved target
prefix `a2a:`). `A2ATurnEngine` mirrors the transcript into the conversation's messages when a turn ends, so
Recents, search, backups and iCloud sync carry agent chats as they do model chats. Reopening a chat loads its local
transcript copy for offline reading and reloads tasks via `ListTasks(contextId)`; the agent stays the source of truth.
`ConversationAgentBinding` participates in backups (backup version 3) and iCloud sync. Deleting an agent chat is
local-only, leaving the agent's context on the server intact. `specs/a2a.instructions.md` holds the contract.

The LiteLLM chat and an A2A agent chat are two chat providers behind one chat screen. The `ChatSession` protocol has two
adapters — `ModelChatSession` over `ChatViewModel` and `AgentChatSession` over `A2ATurnEngine` — and `ChatView`
renders either through the same body, with a target picker that switches between them and remembers the last target
New Chat opens with. `A2ATurnEngine` and the kagent plugin layer (`Shared/Features/Kagent/`) process A2A turns,
human-in-the-loop questions, token usage, tool calls, thinking, and A2UI. Each adapts its transcript into `ChatTranscriptItem`s
and its scroll state into a `ChatScrollState.Snapshot`; the Chat feature's `ChatTranscriptScrollView`, `ChatTranscriptList`,
`MessageBubbleView`, and `ChatComposerField` draw both.

## Chat Execution

`ChatViewModel` resolves the conversation's saved model before the new-chat default and captures it for each turn.
Server IDs that collide with the reserved `openclient:device:` namespace are escaped in the catalog and restored
on the wire. Choosing a model for a chat that already has messages requires confirmation before those earlier
messages and attachments are sent to the server.

```text
ChatViewModel → ChatTurnEngine (ChatCompletionsTurnEngine)
                    └── GenerateImageUseCase / AgentStreamUseCase / StreamMessageUseCase
                         └── ChatRepositoryProtocol
                              └── ChatRepository → APIClient → configured server
```

The same model handles the response and any context summaries. During preparation, the chat keeps a checkpoint so a
rejected prompt can restore the draft or prior response; preflight compaction runs through
`CompactConversationUseCase` inside the engine and persists through the request's compaction closure.

The engine routes models with `.functionCalling` to `AgentStreamUseCase` and `ToolRegistry`; dedicated image models
use the separate image generation flow. The same registry controls date, time and memory tools.

A chat waits for a model selection when the user cleared the default model. It has no model, and server tools and
speech stay off until the user chooses one.

## Conversation Storage and Sync

`ConversationListViewModel` displays local history before requesting synchronization. `ConversationRepository`
shares a `ConversationStorage` actor for local JSON and a `ConversationSyncCoordinator` that coalesces sync requests.
A load decodes each chat's file once and migrates older records on the way. The store keeps a small summary of every
chat, made again only when its file changed, and the widget snapshot is built from those.
`AttachmentRepository` stores attachment files separately, and `ChatDraftStore` saves unsent text for existing chats.
Private Chat keeps its transcript and draft in memory.

When enabled, `CloudSyncManager` uses private iCloud Documents for conversations, drafts, attachments, folders,
profile, memories, custom prompt templates and the agent bindings of A2A chats.
Conversation backups and sync carry the model ID, never runtime caches.

## Share Extension Data Flow

```text
Other App (Telegram, Safari...)
    └── Share Sheet → ShareViewController (extension)
                          ├── Writes attachment binaries   → App Group container/SharePending/
                          ├── Writes ShareExtensionItem JSON → App Group container/share_pending.json
                          └── Opens jackfield://share

jackfield://share → SceneDelegate.handle(url:)
    └── ShareManager.shared.hasPendingShare = true

HomeView.onChange(hasPendingShare)
    └── HomeViewModel.send(.shareItemReceived)
            ├── ShareExtensionStore.load()   → reads JSON
            ├── pendingShareItem = item
            └── pendingConversation = Conversation(modelId: ...)

HomeView.onChange(pendingConversation)
    └── ChatView(shareItem: item)
            └── .task → processShareItemIfNeeded()
                    ├── viewModel.send(.inputChanged(text/url))
                    ├── viewModel.send(.attachmentAdded(...)) per binary
                    ├── ShareExtensionStore.clear()
                    └── HomeViewModel.send(.shareItemConsumed)
```

On iOS and iPadOS, `SendFileToChatIntent` writes the same App Group payload and sets `hasPendingShare` directly.
Both paths populate the composer without sending a message.

## Widget Data Flow

```text
ConversationRepository
    ├── Builds recent and pinned conversation snapshots plus a list of tag names from the chat summaries
    ├── AppGroupStore → group.wtf.stump.jackfield.shared
    └── WidgetCenter.reloadTimelines(ofKind:)

WidgetsExtension-iOS / WidgetsExtension-macOS
    ├── Read WidgetConversation snapshots from AppGroupStore
    ├── Filter the recent snapshot by the selected tag for Tagged Conversations
    ├── Render the shared WidgetsShared views and providers
    └── Open jackfield://new-chat, search, or conversation deep links

NewChatControlWidget → NewChatControlIntent
    └── WidgetControlStore.requestNewChat()
            └── SceneDelegate (iOS/iPadOS) or AppDelegate (macOS) consumes the request on activation
                    └── ShortcutManager.pendingAction = .newChat
```
