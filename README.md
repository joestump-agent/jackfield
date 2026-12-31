<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/branding/wordmark-dark.svg">
    <img src="assets/branding/wordmark-light.svg" alt="Jackfield" width="480">
  </picture>
</p>

<p align="center">
  <strong>Patch through to the model you want.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/License-AGPL%20v3.0-blue?style=flat-square" alt="License" />
  <img src="https://img.shields.io/badge/Platform-iOS%2026.5+%20|%20iPadOS%2026.5+%20|%20macOS%2026.6+-blue?style=flat-square" alt="iOS 26.5+, iPadOS 26.5+, macOS 26.6+" />
  <img src="https://img.shields.io/badge/Swift-6+-orange?style=flat-square&logo=swift" alt="Swift" />
  <img src="https://img.shields.io/badge/Version-1.12.1-brightgreen?style=flat-square" alt="Version 1.12.1" />
</p>

Jackfield is a chat app for iPhone, iPad and Mac that connects to the AI stack you host. Point it at
[LiteLLM](https://github.com/BerriAI/litellm), [Ollama](https://ollama.com), [vLLM](https://docs.vllm.ai),
[llama.cpp](https://github.com/ggml-org/llama.cpp), [LM Studio](https://lmstudio.ai/) or another server with an
OpenAI-compatible API. It can also connect to agents using the [A2A protocol](https://a2a-protocol.org).

A jackfield is a panel of sockets for connecting one telephone line to another. The app does that job for chat, and it
stays out of the conversation: there is no Jackfield server, no account and no analytics.

> [!NOTE]
> Jackfield is a modified version of [OpenClient](https://github.com/artcc/openclient-llm) by Arturo Carretero Calvo, forked in
> December 2026. It is maintained separately, and Arturo is not responsible for it. Please report problems with Jackfield
> here, not to the original project.

There is no App Store, TestFlight or `.dmg` download yet. To use Jackfield today, [build it with Xcode](#build-and-run).

## What it looks like

The app opens on a chat. Everything else is in the drawer beside or over it: pinned chats, a filter by project, the
recent chats and a search field, with **Settings** and **New Chat** at the bottom. On iPhone the drawer slides over the
chat when you tap the button at the top left of a chat or swipe from the left edge. On iPad at regular width and on
Mac it is the sidebar.

## What it connects to

| Part of your stack | Works with | How it connects |
|---|---|---|
| **Gateway** | LiteLLM | Directly. One address for everything behind it, and the most features. |
| **Models** | Ollama, vLLM, llama.cpp, LM Studio | Directly, or through LiteLLM when you run more than one. |
| **Web search** | SearXNG, or a search API | Through LiteLLM. |
| **Tools** | MCP servers over HTTP | Directly, or through LiteLLM. |
| **Skills** | The Skills stored on your LiteLLM server | Through LiteLLM. |
| **Speech** | Speech models with an OpenAI-compatible API, such as Speaches | Directly, or through LiteLLM. |
| **Agents** | A2A 1.0 agents, added by Agent Card URL (with API key, Bearer token, or OpenID Connect) | Directly, separate from your chat server. |

You need only one server to start. Basic chat takes `GET /models` and `POST /chat/completions`, and you can add the rest when
you want it.

Your messages go to the server you set. If that server has cloud providers behind it, it passes your messages on to the one
you pick.

## What you can do

### Talk to a model

- Read answers as they are written, with formatted text, highlighted code blocks and a separate block for the model's
  reasoning.
- Attach photos and PDFs, drag files and text in from another app, or paste them with Command-V on a Mac.
- Dictate a message, and have an answer read aloud in a voice you choose.
- Ask for an image when your stack has a model that makes them.
- Go back to any message to edit it, try again or start a branch.
- Give each chat its own model, system prompt, temperature, top-p and token limit. Save prompts you use often as templates.
- Open a Private Chat when nothing should be kept. It ignores saved memory, and closing it deletes its messages and files.

### Give it tools

- **Personal MCP servers:** connect to them straight from the app, with no sign-in, a bearer token or OAuth.
- **LiteLLM tools:** use the MCP servers that are set up on your LiteLLM server.
- **Server icons:** an MCP server shows its icon from [Simple Icons](https://simpleicons.org) or
  [selfh.st Icons](https://selfh.st/icons) when its name matches one. On a personal MCP server you can choose the icon set,
  give a different icon name, or turn the icon off.
- **Web search:** search through LiteLLM with your own SearXNG, or with a search API.
- **Permissions:** for each MCP tool and built-in tool, pick Ask Every Time, Always Allow or Deny.
- **Tool search:** models look up the MCP tools they need, so a long list does not crowd out your chat.
- **Skills:** turn on Skills that your LiteLLM server stores, upload new ones, or browse the LiteLLM Skill Hub.
- **Built-in tools:** models can read the date and time, your location, your contacts and your reminders, set a reminder,
  search your saved chats, use memory, and ask you a question before they go on. A tool that reads your device needs that
  permission first.
- **Scheduled prompts:** a model can schedule a prompt to run once or on a cron schedule. It runs in its chat while the app
  is open, and a notification brings you the answer.
- **Activity feed:** each round of a tool run shows the model's thinking, then a row per tool call that opens to show its
  arguments and result. A shell call shows the command it ran.

### Chat with A2A agents

- Add A2A agents in **Settings → Agents** by entering an Agent Card URL or server address. Jackfield fetches the card,
  shows its capabilities, and sets up authentication (API key, Bearer token, or OpenID Connect with PKCE).
- Once added, agents appear in the **Agents** section of the chat's target picker. Pick one to chat: replies stream
  over A2A (JSON-RPC over HTTPS with Server-Sent Events) with the same activity feed as any other chat, and an agent
  can ask you questions in the same question sheet.
- **Stop** cancels the task on the server. Leave a chat without stopping it and the agent keeps working: reopening the
  chat from **Recents** attaches back to the task or reloads the context.
- An agent chat is saved on your device as a local conversation (`ConversationTarget.agent`), synced via iCloud with
  an agent binding, and included in backups (backup version 3). Opening a bound chat reloads its tasks from the server
  while keeping a local transcript copy for offline reading. Deleting an agent chat is local-only, leaving the agent's
  copy on the server.

The [A2A agent guide](https://joestump-agent.github.io/jackfield/docs/kagent) covers agent setup.

### Find your way back

- Open the drawer for **Pinned**, **Projects** and **Recents**. Turn on one or more projects to narrow Recents to
  their chats, and type in the drawer's search field to find a chat by title or message text.
- Sort chats into projects, add tags and pin the important ones.
- Mark single messages as favorites, and see every image and file in one gallery.
- Save facts in memory so that you do not repeat yourself. A model can add to it too, and you can edit or delete entries.
- With LiteLLM, keep memory on your server with Memory Cloud, under a namespace that your other devices share.
- Export one chat or a full JSON backup, and restore it on another device ([format](specs/conversation-backup-format.instructions.md)).
- See token counts, generation speed and an estimated cost when your server reports them.

### Use it across Apple devices

- Turn on iCloud sync for chats, files, memory, prompt templates and the settings of your MCP servers. Sign-ins stay on each device.
- Start from a widget, Control Center, Siri, Shortcuts, the Share Sheet or the Mac menu bar.
- Open the app from a link: `jackfield://chat?text=...`, `jackfield://chat?url=...` or `jackfield://conversation?id=...`.
- Pick one of five app icons on iPhone and iPad.
- Read the app in English, Spanish, French, Italian, German, Portuguese (Portugal), Japanese, Dutch, Greek or Swedish.

## Build and run

You need Xcode 26 or later, and a device or simulator with iOS or iPadOS 26.5 or later, or a Mac with macOS 26.6 or later.

1. Clone the repository and open the project:

   ```bash
   git clone https://github.com/joestump-agent/jackfield.git
   cd jackfield
   open openclient-llm.xcodeproj
   ```

2. Pick the `openclient-llm` scheme for iPhone and iPad, or `openclient-llm-macOS` for Mac, then run it. For the Mac app,
   choose your team in **Signing & Capabilities** first: a build without a team cannot save the server settings.
3. Make your first connection: choose **Set Up Your Server**, enter its URL and test the connection. You can also
   choose **Set Up Later** and add the server in **Settings → Server** whenever you are ready.

| Server | URL to enter |
|---|---|
| LiteLLM | `http://your-server:4000` |
| Ollama | `http://your-server:11434/v1` |
| vLLM | `http://your-server:8000/v1` |
| llama.cpp | `http://your-server:8080/v1` |
| LM Studio | `http://your-server:1234/v1` |

Jackfield adds paths such as `/models` to the URL and changes nothing else, so the model servers need the `/v1` and LiteLLM
does not. If the server asks for an API key, enter it in the app. The key is kept in the Keychain and sent as a bearer token.

### Self-hosting guides

Both guides use Docker Compose and include the files you need:

- [LiteLLM.md](LiteLLM.md) sets up LiteLLM with a database, your local models and SearXNG for web search. Start here if you
  want every feature. Cloud providers are an optional step at the end.
- [Ollama.md](Ollama.md) sets up Ollama alone, on a CPU or an NVIDIA GPU.

## Under the hood

Jackfield is written in Swift 6 and SwiftUI. Code for both apps lives in `Shared/`, sorted by feature, and follows MVVM with
use cases, repositories and managers. [ARCHITECTURE.md](ARCHITECTURE.md) has the full picture.

| Part | Built with |
|---|---|
| Server chat | URLSession with server-sent events |
| OAuth for personal MCP servers, OpenID Connect for A2A agents | AppAuth |
| A2A agents | JSON-RPC 2.0 over HTTPS with Server-Sent Events (SSE) |
| Code and JSON syntax highlighting | Highlightr |
| Keys and tokens | Keychain |
| Widgets, controls, Siri and Shortcuts | WidgetKit and AppIntents |
| Code checks | SwiftLint |

## Take part

[Open an issue](../../issues) to report a problem or ask for a feature. To change the code, start with
[CONTRIBUTING.md](CONTRIBUTING.md).

## Credits and license

Jackfield is built on [OpenClient](https://github.com/artcc/openclient-llm), created by
[Arturo Carretero Calvo](https://github.com/ArtCC). Jackfield is maintained by [Joe Stump](https://github.com/joestump).

The project is licensed under the [GNU Affero General Public License v3.0](LICENSE). The original copyright notices remain
in the source files.
