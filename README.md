<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/wordmark-dark.svg">
    <img src="assets/branding/wordmark-light.svg" alt="Jackfield" width="480">
  </picture>
</p>

<p align="center">
  <strong>Native AI chat for LiteLLM, Ollama and OpenAI-compatible servers on iPhone, iPad and Mac.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/License-AGPL%20v3.0-blue?style=flat-square" alt="License" />
  <img src="https://img.shields.io/badge/Platform-iOS%2026.5+%20|%20iPadOS%2026.5+%20|%20macOS%2026.6+-blue?style=flat-square" alt="iOS 26.5+, iPadOS 26.5+, macOS 26.6+" />
  <img src="https://img.shields.io/badge/Swift-6+-orange?style=flat-square&logo=swift" alt="Swift" />
  <img src="https://img.shields.io/badge/Version-1.8.0-brightgreen?style=flat-square" alt="Version 1.8.0" />
</p>

Jackfield lets you chat offline on a compatible device or connect directly to your AI server. No Jackfield account or subscription is required.
Requests may still reach providers configured behind your server. Downloading an on-device model contacts Hugging Face. The app has no analytics, purchases, or subscriptions.

> [!NOTE]
> Jackfield is a modified version of [OpenClient](https://github.com/artcc/openclient-llm) by Arturo Carretero Calvo, forked in
> December 2026. It is maintained separately, and Arturo is not responsible for it. Please report problems with Jackfield
> here, not to the original project.

It works with [LiteLLM](https://github.com/BerriAI/litellm), [Ollama](https://ollama.com), [LM Studio](https://lmstudio.ai/) and other OpenAI-compatible servers that provide the endpoints used by your selected features.

## Screenshots

<p align="center">
  <img src="assets/iPhone/1.png" width="185" alt="Models" />&nbsp;&nbsp;
  <img src="assets/iPhone/2.png" width="185" alt="New Chat" />&nbsp;&nbsp;
  <img src="assets/iPhone/3.png" width="185" alt="Chat" />&nbsp;&nbsp;
  <img src="assets/iPhone/4.png" width="185" alt="Chats" />
</p>

## Highlights

| | |
|---|---|
| **On Device** | Chat offline with Apple Intelligence or a downloaded MLX model on a compatible iPhone, iPad, or Mac. |
| **Your server** | Connect to LiteLLM, Ollama, or another server that implements the OpenAI-compatible endpoints you use. |
| **Rich conversations** | Stream Markdown, attach images and PDFs, use speech features, and generate images with compatible models. |
| **Tools and agents** | Use server-configured web search, function calling, and MCP tools from LiteLLM or servers you add yourself. |
| **Apple ecosystem** | Sync with iCloud and use Share Sheet, Shortcuts, widgets, Control Center, and the macOS menu bar companion. |
| **Open source** | Review, modify, and share the complete project under the GNU AGPL v3.0. |

## Features

**Chat**
- Real-time streaming responses with Markdown and code block rendering
- Collapsible Thinking block for reasoning models (DeepSeek, o1, Gemini Thinking, and more)
- Attach photos, camera shots, and PDF documents for multimodal conversations
- Drag and drop text, images, and files from any app directly into the chat (Split View, Stage Manager, Finder on macOS)
- Dictate messages with Speech-to-Text; have responses read aloud with Text-to-Speech
- Generate images with dedicated LiteLLM image models and receive images returned in chat-completion streams
- Web search powered by your server's configured provider (Brave, Firecrawl, and more)
- Agentic tool-calling loop for models that support function calling
- Compatible on-device models can use date, time and memory offline. Enable server tools per chat for configured web search, image tools and MCP. Manage individual built-ins in **Settings → Tools**.
- MCP (Model Context Protocol) tools — connect to external services (GitHub, filesystems, databases, and more) through MCP servers configured on your LiteLLM backend; discover, enable, and execute them from the chat input bar
- Personal MCPs — connect directly to MCP servers without LiteLLM over Streamable HTTP or legacy HTTP + SSE, with per-server Test Connection, none/bearer/OAuth 2.1 authentication, and per-server tool permissions managed in Settings
- Favourite any message to bookmark it and jump back instantly
- Custom system prompt and model parameters (temperature, max tokens, top-p) per conversation

**Conversations**
- Organize chats into folders, move several at once, and filter by tags without changing their order in history
- Search across all conversations and pin chats for quick access
- Branch from any message to explore alternative responses; edit and regenerate
- Media & Files gallery: browse all attached images and documents in one place
- Share content from any app (Safari, Telegram, Photos, Files...) directly into a new conversation via the system Share sheet
- Deep-link into the app with `jackfield://chat?text=...`, `jackfield://chat?url=...`, or `jackfield://conversation?id=...` for third-party automation
- Apple Shortcuts integration: "New Chat", "Search Chats", and "Send File to Chat" actions available in the Shortcuts app and via Siri
- Control Center toggle: add a "New Chat" button for instant one-tap access on iPhone, iPad, and Mac
- Native iOS, iPadOS, and macOS widgets: New Chat and Search (small); Quick Actions and Continue Chat (medium); and Recent, Pinned, or Tagged Conversations (medium/large)
- Optional iCloud sync for conversations, attachments, personal context, memory, custom prompt templates, and personal MCP servers across supported iPhone, iPad, and Mac devices
- Export individual conversations or full JSON backups, and restore backups on another device ([format specification](specs/conversation-backup-format.instructions.md))
- Private Chat: start a session-only chat whose messages and attachments are discarded when you close it; personal memory is neither read nor changed
- Token usage per message and estimated conversation cost when the backend returns usage and pricing metadata

**Models**
- Browse available models with capability badges supplied by `/model/info`, plus best-effort Ollama capability detection
- Model detail sheet showing available context, pricing, provider, mode, and capability metadata
- Voice selector for Text-to-Speech models
- Switch models per conversation

**Personalization**
- Prompt template library: save and reuse system prompts for any workflow
- User profile: set your name and context so every model addresses you personally
- Memory: save facts and preferences (manually or let the model save them automatically); injected into every conversation's system prompt and synced when iCloud synchronization is enabled
- Localized in English, Spanish, French, Italian, German, Portuguese (Portugal), Japanese, Dutch, Greek, and Swedish

**macOS**
- Menu bar companion for instant access without opening the main window
- Native desktop and Notification Center widgets with conversation shortcuts, pinned and tagged chats, search, and New Chat

There are no App Store, TestFlight, or `.dmg` downloads yet. To try Jackfield, [build it from source](#usage).

## Technologies

| Technology | Purpose |
|-----------|---------|
| Swift 6+ | Language |
| SwiftUI | UI Framework |
| Foundation Models | On-device chat with Apple Intelligence |
| MLX Swift LM | Local inference with downloadable models |
| Liquid Glass | Design language (iOS 26+) |
| async/await | Concurrency |
| URLSession + SSE | Networking & streaming |
| Keychain | Secure storage |
| SwiftLintPlugins | Build-time code linting |
| SF Symbols | Iconography |
| AppIntents | Apple Shortcuts, Siri & Control Center integration |
| WidgetKit | Native iOS, iPadOS, and macOS widgets plus a New Chat system control |
| AppAuth | OAuth 2.1 sign-in for personal MCP servers |

## Architecture

The project follows **MVVM + UseCase + Repository + Manager** with Swift strict concurrency and `async/await`. Code is organized by feature under `Shared/`, shared across iOS and macOS targets. Platform-specific UI lives in each target's own folder.

See [ARCHITECTURE.md](ARCHITECTURE.md) for the full project tree and layer responsibilities.

## Usage

1. **Clone** the repository:
   ```bash
   git clone https://github.com/joestump-agent/openclient-llm.git
   cd openclient-llm
   ```
2. **Open** in Xcode:
   ```bash
   open openclient-llm.xcodeproj
   ```
3. **Run** with the `openclient-llm` scheme for iOS/iPadOS or `openclient-llm-macOS` for macOS, selecting the corresponding
   device, simulator, or Mac destination.
4. **Choose a model.** For offline chat, skip server setup and open **Models → On Device** to select Apple Intelligence or download a compatible MLX model.
5. **For server chat**, enter the server URL on the welcome screen or later in Settings and test the connection:
   - **LiteLLM**: `http://your-server:4000`
   - **Ollama** (direct): `http://your-server:11434/v1`
   Jackfield appends API paths to this value without adding or removing `/v1`: LiteLLM uses paths such as
   `/models` and `/chat/completions`, while direct Ollama requires its `/v1` OpenAI-compatible base.
   If your server requires authentication, enter its API key in the app; Jackfield stores it in Keychain and sends it as
   a Bearer token.

### Requirements

- Xcode 26+
- iOS 26.5+ / iPadOS 26.5+ / macOS 26.6+
- For offline chat, Apple Intelligence must be available or a compatible MLX model must be installed on a supported Apple silicon device.

For server chat, choose one of the following:

- A running [LiteLLM](https://docs.litellm.ai/) server — recommended backend; proxies [Ollama](https://ollama.com) and cloud providers (OpenAI, Anthropic, Google...) under a single endpoint. See [LiteLLM.md](LiteLLM.md).
- **Or** a running [Ollama](https://ollama.com) instance directly (OpenAI-compatible `/v1` endpoint). See [Ollama.md](Ollama.md). Note: using Ollama through LiteLLM is preferred as it unlocks multi-provider support, virtual keys, and cost tracking.
- **Or** another OpenAI-compatible server that implements `GET /models` and `POST /chat/completions`; endpoints for
  optional features are required only when those features are used.

### Self-hosting guides

Jackfield works with servers that implement the OpenAI-compatible endpoints used by the selected features. Basic server chat
requires model listing and chat completions; LiteLLM-only enrichment and search are optional. The two common setups are:

- **Ollama only** — run open-source models locally on your own hardware.
- **LiteLLM + Ollama** — add a proxy layer to combine local models with cloud providers (OpenAI, Anthropic, Google...) under a single endpoint.

The guides below cover Docker Compose configurations, reference `.env` files, and common operational commands:

- [Ollama.md](Ollama.md) — Run Ollama with Docker (CPU and NVIDIA GPU)
- [LiteLLM.md](LiteLLM.md) — Run LiteLLM with Docker (Postgres, local + cloud models)

## License

This project is licensed under the [GNU Affero General Public License v3.0](LICENSE). The original copyright notices
remain in the source files.

## Contributing

**OpenClient is not accepting external contributions at this time.** Please do not open pull requests.
See [CONTRIBUTING.md](CONTRIBUTING.md) for how to report bugs or suggest features.

## Feedback

To suggest features or report bugs, open an [issue](../../issues).

## Credits

Jackfield is built on [OpenClient](https://github.com/artcc/openclient-llm), created by
[Arturo Carretero Calvo](https://github.com/ArtCC). Jackfield is maintained by [Joe Stump](https://github.com/joestump).

<p align="center">
  <strong>Your AI. Your server. Your rules.</strong>
</p>
