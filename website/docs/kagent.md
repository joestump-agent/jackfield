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

For OpenID Connect, register Jackfield as a public client with your sign-in provider:

| Setting | Value |
| --- | --- |
| Redirect URI | `jackfield://a2a-oauth-callback` |
| Scopes | `openid profile email offline_access` |
| Client secret | None. Jackfield is a public client. |

`offline_access` lets Jackfield renew your session without asking you to sign in again.

## Chat with an agent

- Once saved, agents appear in the **Agents** section of the chat's target picker, the menu in the chat's title area. Choosing an agent starts a new chat with it.
- Your agent chats appear in the drawer's **Recents** list beside your model chats — a panel over the chat on iPhone, the sidebar on iPad and Mac — and drawer search finds them by title or message text. Pull down on the list, or choose **Refresh** from its More menu on Mac, to load it again.
- Send a message in the agent's chat. The reply streams in over A2A using JSON-RPC 2.0 over HTTPS with Server-Sent Events (SSE), with the same activity feed as any chat: the agent's thinking, then a card for each round of tool calls, whose rows open to show the arguments and output. A run of tool calls in a row folds into one row, such as "12 commands". **Show Agent Debug Details** in **Settings → General** applies here too.
- When an agent asks a question with human-in-the-loop (`ask_user`), the question opens in the same sheet as in any chat. Pick a choice, type an answer, or skip it. While a question waits, the composer sends nothing, and **Stop** cancels the waiting run. A chat reopened from Recents that is waiting for an answer shows an **Answer** button.
- **Stop** ends the reply and cancels the task on the server (`cancelTask`). If the cancel does not reach the server, the chat says so, because the task may still be going. If the agent had already finished, the chat shows the whole reply.
- Only **Stop** cancels a run. Closing the drawer, opening another chat, and **New Chat** all leave the agent working. Reopening an agent chat from Recents loads its local transcript copy for offline reading and reloads tasks via `ListTasks(contextId)`; if the agent is still working, the chat attaches back to the task and follows the run to its end. On iPhone and iPad a reply keeps streaming for a while after you leave the app.
- Deleting an agent chat is local-only: a confirmation note explains that the agent's copy remains with the agent on the server.
- With **Show Token Usage** turned on in **Settings → General**, replies display token usage reported by the agent.

## Where your data goes

Your messages to an agent go directly to the agent's endpoint, which passes them to the model and tools that the agent uses. Jackfield saves each agent chat as a local conversation on your device (`ConversationTarget.agent`), as it does a chat with a model, so the chat is in the drawer's list, in backups (backup version 3), and in iCloud sync with an agent binding (`ConversationAgentBinding`) when you turn it on. Opening a bound chat reloads its tasks from the server.

## Limits

- Jackfield answers an agent's `ask_user` questions, but not a request to approve a tool call or any other kind of request. When an agent waits on one of those, start a new chat.
- Jackfield does not load images that an agent links to.
