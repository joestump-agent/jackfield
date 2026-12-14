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
  <img src="https://img.shields.io/badge/Version-1.8.0-brightgreen?style=flat-square" alt="Version 1.8.0" />
</p>

Jackfield is a chat app for iPhone, iPad and Mac that connects you to a model on your device or on a server you pick.
That can be Apple Intelligence, a small model you download, or anything behind [LiteLLM](https://github.com/BerriAI/litellm),
[Ollama](https://ollama.com), [LM Studio](https://lmstudio.ai/) or another server with an OpenAI-compatible API.

A jackfield is a panel of sockets for connecting one telephone line to another. The app does that job for chat, and it
stays out of the conversation: there is no Jackfield server, no account and no analytics.

> [!NOTE]
> Jackfield is a modified version of [OpenClient](https://github.com/artcc/openclient-llm) by Arturo Carretero Calvo, forked in
> December 2026. It is maintained separately, and Arturo is not responsible for it. Please report problems with Jackfield
> here, not to the original project.

There is no App Store, TestFlight or `.dmg` download yet. To use Jackfield today, [build it with Xcode](#build-and-run).

## What it looks like

<p align="center">
  <img src="assets/iPhone/1.png" width="185" alt="The Models screen, with on-device and server models" />&nbsp;&nbsp;
  <img src="assets/iPhone/2.png" width="185" alt="Choosing between a server model and an on-device model in a new chat" />&nbsp;&nbsp;
  <img src="assets/iPhone/3.png" width="185" alt="A chat with a code answer" />&nbsp;&nbsp;
  <img src="assets/iPhone/4.png" width="185" alt="The list of chats, each labeled with its model" />
</p>

## Where the model runs

| Connect to | What you need | Good to know |
|---|---|---|
| **Your device** | Apple Intelligence, or a Qwen3 model downloaded in the app | Text chat works offline. Downloads come from Hugging Face. |
| **LiteLLM** | A LiteLLM server | The most features: many providers, web search, MCP tools, Skills and cost estimates. |
| **Ollama** | An Ollama server | Open models on hardware you own. |
| **Another server** | `GET /models` and `POST /chat/completions` | Enough for basic chat. Speech, images and search need more endpoints. |

A server can pass your messages on to the providers set up behind it. That part is between you and the server.

## What you can do

### Talk to a model

- Read answers as they are written, with formatted text, code blocks and a separate block for the model's reasoning.
- Attach photos and PDFs, or drag files and text in from another app.
- Dictate a message, and have an answer read aloud in a voice you choose.
- Ask for an image when your server has a model that makes them.
- Go back to any message to edit it, try again or start a branch.
- Give each chat its own system prompt, temperature, top-p and token limit. Save prompts you use often as templates.
- Open a Private Chat when nothing should be kept. It ignores saved memory, and closing it deletes its messages and files.

### Give it tools

- **Personal MCP servers:** connect to them straight from the app, with no sign-in, a bearer token or OAuth.
- **LiteLLM tools:** use the MCP servers and web search that are set up on your LiteLLM server.
- **Permissions:** for each MCP tool, pick Ask Every Time, Always Allow or Deny.
- **Tool search:** models look up the MCP tools they need, so a long list does not crowd out your chat.
- **Skills:** turn on Skills that your LiteLLM server stores, or upload new ones.
- **On-device chats:** the date, time and memory tools work offline. Server tools stay off until you allow them in that chat.

### Find your way back

- Sort chats into folders, add tags, pin the important ones and search all of them.
- Mark single messages as favorites, and see every image and file in one gallery.
- Save facts in memory so that you do not repeat yourself. A model can add to it too, and you can edit or delete entries.
- Export one chat or a full JSON backup, and restore it on another device ([format](specs/conversation-backup-format.instructions.md)).
- See token counts and an estimated cost when your server reports them.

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
   git clone https://github.com/joestump-agent/openclient-llm.git
   cd openclient-llm
   open openclient-llm.xcodeproj
   ```

2. Pick the `openclient-llm` scheme for iPhone and iPad, or `openclient-llm-macOS` for Mac, then run it.
3. Make your first connection:
   - **On your device:** choose **Set Up Later**, then open **Models → On Device**. Use Apple Intelligence, or download a
     model. Downloaded models need a physical device with Apple silicon.
   - **On a server:** choose **Set Up Your Server**, enter its URL and test the connection.

| Server | URL to enter |
|---|---|
| LiteLLM | `http://your-server:4000` |
| Ollama | `http://your-server:11434/v1` |

Jackfield adds paths such as `/models` to the URL and changes nothing else, so Ollama needs the `/v1` and LiteLLM does not.
If the server asks for an API key, enter it in the app. The key is kept in the Keychain and sent as a bearer token.

### Self-hosting guides

Both guides use Docker Compose and include the files you need:

- [LiteLLM.md](LiteLLM.md) sets up LiteLLM with a database, and with local and cloud models behind one address. Start here if
  you want every feature. It can use Ollama too.
- [Ollama.md](Ollama.md) sets up Ollama alone, on a CPU or an NVIDIA GPU.

## Under the hood

Jackfield is written in Swift 6 and SwiftUI. Code for both apps lives in `Shared/`, sorted by feature, and follows MVVM with
use cases, repositories and managers. [ARCHITECTURE.md](ARCHITECTURE.md) has the full picture.

| Part | Built with |
|---|---|
| On-device chat | Foundation Models and MLX Swift LM |
| Server chat | URLSession with server-sent events |
| OAuth for personal MCP servers | AppAuth |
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
