---
title: kagent agents
description: Sign in to a kagent server and chat with its agents from Jackfield.
---

[kagent](https://kagent.dev) runs AI agents on Kubernetes. Jackfield can sign in to a kagent 1.0 server and chat with the agents on it. kagent is separate from your chat server, so it works with or without LiteLLM.

## What you need

- kagent 1.0 at an address your device can reach. Jackfield calls its gRPC-Web API under `/api`.
- An OpenID Connect provider in front of kagent, such as [Pocket ID](https://pocket-id.org). kagent reads who you are from the access token but does not check the token itself, so put it behind a proxy that does.

## Register Jackfield with your provider

Add Jackfield to your provider once, as a public client that uses the authorization code flow with PKCE:

| Setting | Value |
| --- | --- |
| Redirect URI | `jackfield://kagent-oauth-callback` |
| Scopes | `openid profile email offline_access` |
| Client secret | None. Jackfield is a public client. |

`offline_access` lets Jackfield renew your session without asking you to sign in again. Copy the client ID that the provider gives you.

## Sign in

1. In Jackfield, choose the Settings gear at the bottom of the drawer, then **Agents**.
2. Enter the **Server URL** of kagent, such as `https://kagent.example.com`. Jackfield adds `/api` itself.
3. Enter the **Sign-in Provider**, the issuer URL of your provider, such as `https://id.example.com`. Leave it empty when the provider serves its OpenID Connect metadata from the kagent address.
4. Enter the **OAuth Client ID**.
5. Choose **Sign In** and finish on the provider's page.

Settings then shows who you are signed in as. The tokens are kept in the Keychain on that device and are not synced, so you sign in on each device. Changing the server URL to another host or port signs you out.

## Chat with an agent

- Once you are signed in, agents appear in the **Agents** section of the chat's target picker, the menu in the chat's title area. Choosing an agent starts a new chat with it. Your agent chats are rows in the drawer's Recents beside your model chats — a panel over the chat on iPhone, the sidebar on iPad and Mac — and the drawer's search finds them too. Pull down on the list, or choose **Refresh** from its More menu on Mac, to load it again.
- Send a message in the agent's chat. The session is created on the server with your first message and named after its first line.
- The reply streams in with the same activity feed as any chat: the agent's thinking, then a card for each round of tool calls, whose rows open to show the arguments and output. A run of tool calls in a row folds into one row, such as "12 commands". **Show Agent Debug Details** in **Settings → General** applies here too.
- When an agent asks you something with its `ask_user` tool, the question opens in the same sheet as in any chat. Pick a choice, type an answer or skip it. While a question waits, the composer sends nothing, and **Stop** cancels the waiting run. A chat reopened from Recents that is waiting for an answer shows an **Answer** button.
- **Stop** ends the reply and cancels the run on the server. If the cancel does not reach the server, the chat says so, because the run may still be going. If the agent had already finished, the chat shows the whole reply.
- Only **Stop** cancels a run. Closing the drawer, opening another chat, **New Chat**, and opening another session all leave the agent working. Open the chat again from Recents and it is still there, its reply still coming in.
- If the reply stops arriving while the agent is still working, for example because the app went to the background, the chat loads the session again once it is back in front and follows the run to its end. On iPhone and iPad a reply keeps streaming for a while after you leave the app.
- Recents lists your agent chats beside your model chats, the one updated last first. Choose one to open it. The chat loads the session from the server and shows the copy saved on the device until that answers. If its agent is still working, the chat follows the run.
- With **Show Token Usage** on in **Settings → General**, each reply shows the tokens that the agent's run used.

## Where your data goes

Your messages to an agent go to the kagent server, which passes them to the model and tools that the agent uses. Jackfield also saves each agent chat on the device, as it does a chat with a model, so the chat is in the drawer's list, in backups and in iCloud sync when you turn it on. The kagent server keeps the session too: opening a chat again loads it from the server.

## Limits

- Jackfield answers an agent's `ask_user` questions, but not a request to approve a tool call or any other kind of request. When an agent waits on one of those, start a new chat.
- Signing out closes your open chats. Their runs go on on the server. The chats stay in Recents on that device, and open again once you sign in.
- Jackfield does not load images that an agent links to.

## Keep kagent on your network

By default, kagent's API for agents and their templates does not ask who is calling. Anyone who can reach it can change what an agent is told to do. Keep the kagent API on your network or behind your proxy, and read an agent's answers as text from whoever could reach that server.
