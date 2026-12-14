---
title: Getting started
description: Install Jackfield from source, then chat with a model on your device or on your own server.
---

Jackfield is a chat app for iPhone, iPad and Mac. It can run a model on your device, or connect to an AI server that you choose. You do not need a Jackfield account.

## Before you start

- iOS 26.5, iPadOS 26.5 or macOS 26.6, or later.
- A Mac with Xcode 26 or later. There is no App Store, TestFlight or `.dmg` download yet, so you [build the app from source](./build-from-source.md).

## Chat on your device

This needs no server.

1. On the welcome screen, choose **Set Up Later**.
2. Open **Models** and find **On Device**.
3. Choose Apple Intelligence if it is ready, or download one of the listed models.
4. Start a new chat.

See [On-device models](./on-device-models.md) for what each option needs.

## Chat with your server

1. On the welcome screen, choose **Set Up Your Server**. You can also do this later in **Settings**.
2. Enter the server URL:

   | Server | URL |
   | --- | --- |
   | LiteLLM | `http://your-server:4000` |
   | Ollama | `http://your-server:11434/v1` |
   | LM Studio or another server | The base URL of its OpenAI-compatible API |

3. Enter an API key if your server needs one. Jackfield keeps it in the Keychain.
4. Test the connection and finish setup.

Jackfield adds paths such as `/models` and `/chat/completions` to the URL you enter. It does not add or remove `/v1`, so Ollama needs `/v1` in the URL and LiteLLM does not.

### Which server should I use?

[LiteLLM](./litellm.mdx) works with the most features. It puts local models and cloud providers behind one address, and it adds web search, MCP tools, Skills and cost estimates.

[Ollama](./ollama.mdx) is the simpler choice if you only want to run open models on your own hardware.

Any other server works for basic chat if it supports `GET /models` and `POST /chat/completions`. Speech, image and search features need more endpoints.

## Where your data goes

Chats with an on-device model are processed on your device. Chats with a server model go straight to the server you set, and that server may pass them to the providers you configured on it. The app has no analytics. The [privacy policy](pathname:///privacy.html) has the full details.

## Next steps

- [Add MCP servers](./mcp-servers.md) so models can use outside tools.
- [Turn on Skills](./skills.md) from your LiteLLM server.
