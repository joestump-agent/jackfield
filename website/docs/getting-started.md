---
title: Getting started
description: Install Jackfield from source, then connect it to LiteLLM, Ollama, vLLM or another server you host.
---

Jackfield is a chat app for iPhone, iPad and Mac that connects to the AI stack you host. You bring the server. There is no Jackfield account.

## Before you start

- iOS 26.5, iPadOS 26.5 or macOS 26.6, or later.
- A Mac with Xcode 26 or later. There is no App Store, TestFlight or `.dmg` download yet, so you [build the app from source](./build-from-source.md).
- A server with an OpenAI-compatible API that your device can reach. If you do not have one yet, the [Ollama guide](./ollama.mdx) is the shortest way there.

## Connect your server

1. On the welcome screen, choose **Set Up Your Server**. You can also choose **Set Up Later** and add the server in **Settings → Server** whenever you are ready.
2. Enter the server URL. These are the default ports:

   | Server | URL |
   | --- | --- |
   | LiteLLM | `http://your-server:4000` |
   | Ollama | `http://your-server:11434/v1` |
   | vLLM | `http://your-server:8000/v1` |
   | llama.cpp | `http://your-server:8080/v1` |
   | LM Studio | `http://your-server:1234/v1` |

3. Enter an API key if your server needs one. Jackfield keeps it in the Keychain and sends it as a bearer token.
4. Test the connection and finish setup.

Jackfield adds paths such as `/models` and `/chat/completions` to the URL you enter. It does not add `/v1`, so the model servers need `/v1` in the URL and LiteLLM does not. When the URL ends in `/v1`, Jackfield does not add a second `/v1` to the paths that start with it.

If the test fails, check that the server listens on your network and not only on `localhost`. Many model servers start that way.

## Find your chats

The app opens on a chat. The rest is in the drawer: **Pinned**, the **Projects** toggles, **Recents**, and a bar at the bottom with **Settings**, a search field and **New Chat**. On iPhone, tap the button at the top left of a chat or swipe in from the left edge to open it. On iPad at regular width and on Mac it is the sidebar.

## Pick a layout

**One model server.** Connect Jackfield straight to [Ollama](./ollama.mdx), vLLM, llama.cpp or LM Studio. This is enough for chat, and you can add [personal MCP servers](./mcp-servers.md).

**A gateway.** Put [LiteLLM](./litellm.mdx) in front when you run more than one model server, or when you want web search, Skills, Memory Cloud or cost estimates. The guide includes SearXNG, so search works without an API key.

| Feature | One model server | Behind LiteLLM |
| --- | --- | --- |
| Chat | Yes | Yes |
| Personal MCP servers | Yes | Yes |
| MCP servers set up on LiteLLM | No | Yes |
| Web search | No | Yes |
| Skills and Memory Cloud | No | Yes |
| Speech models on your server | Yes, with a speech server in Settings | Yes |

To use a speech server without LiteLLM, such as [Speaches](https://speaches.ai), open **Settings → Server** in Jackfield and fill in **Speech** with the server address, which may end in `/v1`, a speech-to-text model and a text-to-speech model. Jackfield sends your recordings and the text it reads aloud to that server.

Dictation also works without a speech model on your server, with Apple's speech recognition.

**Agents.** To chat with agents that run on [kagent](./kagent.md), sign in to it as well. It is separate from your chat server and works with either layout.

## Tell Jackfield what a model can do

Tools and pictures are offered only to models that can use them. Ollama and LiteLLM report that to the app. vLLM, llama.cpp and LM Studio do not when you connect to them directly, so set it yourself:

1. Open **Settings → Models → Chat** and select the model.
2. Turn off **Automatic capabilities**.
3. Turn on what the model can do, such as **Tools** or **Vision**, and choose **Done**.

The server has to allow tools as well. For vLLM, that means starting it with `--enable-auto-tool-choice` and a `--tool-call-parser` that fits the model.

## Where your data goes

Chats go straight to the server you set. If that server has cloud providers behind it, it passes a chat on to the one whose model you picked. The app has no analytics. The [privacy policy](pathname:///privacy.html) has the full details.

## Next steps

- [Set up LiteLLM with SearXNG](./litellm.mdx) for web search and more than one model server.
- [Add MCP servers](./mcp-servers.md) so models can use your tools.
- [Choose what the built-in tools may do](./built-in-tools.mdx), such as reading your location or setting a reminder.
- [Turn on Skills](./skills.md) from your LiteLLM server.
- [Sign in to kagent](./kagent.md) to chat with its agents.
