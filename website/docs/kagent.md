---
title: A2A agents
description: Add A2A agents by Agent Card URL and chat with them in Jackfield.
---

Jackfield connects to AI agents that speak the [A2A protocol](https://a2a-protocol.org/v1.0.0/specification). A2A agents run separately from your chat server, so they work with or without LiteLLM.

## What you need

- An A2A agent endpoint or Agent Card URL (such as `https://agent.example.com/.well-known/agent-card.json`).
- The security requirements declared by the agent card, if any: an API key, a Bearer token, or an OpenID Connect provider (such as [Pocket ID](https://pocket-id.org)).

## Add an agent

1. In Jackfield, open **Settings → Agents** (from the gear icon at the bottom of the drawer) and choose **Add Agent**.
2. Enter the **Agent Card URL** or server address.
3. Jackfield fetches `/.well-known/agent-card.json` from the server, displaying the agent's name, description, capabilities, and security requirements.
4. If the agent requires authentication:
   - **API Key**: Enter the key name and secret. Jackfield stores it in the device Keychain.
   - **Bearer Token**: Enter the bearer token. Stored in the device Keychain.
   - **OpenID Connect**: Choose **Sign In** to complete the authorization code flow with PKCE in your browser.
5. Choose **Save Agent**.

The agent is saved locally on that device. Credentials stay in the Keychain and are sent only to that agent's origin.

## Chat with an agent

- Once saved, agents appear in the **Agents** section of the chat's target picker (in the chat's title area). Choosing an agent starts a new chat with it.
- Your agent chats appear in the drawer's **Recents** list beside your model chats, and drawer search finds them by title or message text.
- Messages travel over A2A using JSON-RPC 2.0 over HTTPS with Server-Sent Events (SSE).
- The reply streams in with the same activity feed as any chat: the agent's thinking, then a card for each round of tool calls, arguments, and outputs.
- When an agent asks a question with human-in-the-loop (`ask_user`), the question opens in the same sheet as in any chat. Pick a choice, type an answer, or skip it.
- **Stop** cancels the task on the server (`cancelTask`).
- Reopening an agent chat from Recents loads its local transcript copy for offline reading and reloads tasks via `ListTasks(contextId)`. If the agent is still working, the chat attaches back to the task.
- Deleting an agent chat is local-only: a confirmation note explains that the agent's copy remains with the agent on the server.
- With **Show Token Usage** turned on in **Settings → General**, replies display token usage reported by the agent.

## Where your data goes

Your messages to an agent go directly to the agent's endpoint. Jackfield saves each agent chat as a local conversation on your device (`ConversationTarget.agent`), synced via iCloud with an agent binding (`ConversationAgentBinding`), and included in backups (backup version 3). Opening a bound chat reloads its tasks from the server.
