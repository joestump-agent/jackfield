---
title: Skills
description: Turn on Skills from your LiteLLM server and use them in chats.
---

A Skill is a folder with a `SKILL.md` file that tells a model how to do a task. Your LiteLLM server stores the Skills, adds the ones you turn on to your chats, and runs their code in its own sandbox.

## What you need

- A LiteLLM server with a database. The setup in the [LiteLLM guide](./litellm.mdx) includes one.
- For Skills that run code, a Docker, Podman or Kubernetes sandbox on the LiteLLM host.

## Turn on a Skill

1. Open **Settings → Skills**.
2. Choose **Load Skills** to fetch the list from your server.
3. Choose **Manage Skills** and turn on the ones you want.

Every Skill you turn on is attached to new messages that you send to your server, in all chats. Turn a Skill off when you do not need it.

If you change your server or API key, the app starts again with no Skills turned on.

## Upload a Skill

1. Put the Skill in one folder, with `SKILL.md` at the root of that folder.
2. Compress the folder as a `.zip` file. It must contain only that one top-level folder.
3. In **Manage Skills**, choose **Upload Skill** and pick the file.

## Browse the Skill Hub

LiteLLM keeps a catalog of Skills, the Skill Hub. To look through it, open **Settings → Skills → Browse Skill Hub**. You can search, filter by tag, sort the list and read each Skill's details and its `SKILL.md`. Browsing does not turn a Skill on or off. The [LiteLLM guide](./litellm.mdx) has the server side.

## Install a Skill from the Skill Hub

The Skill Hub is the catalog of Skills on a LiteLLM server. It needs LiteLLM 1.110.0 or later.

1. In **Settings**, under **Skills**, choose **Browse Skill Hub**.
2. Open a Skill and choose **Install Skill**. The app copies the Skill to the Skills on your server.
3. Choose **Manage Skills** and turn the Skill on.

A Hub entry holds one Skill. An entry that points to a repository has no files to install, and the app shows where it
points. To use the Skills in that repository, your LiteLLM admin imports each Skill folder into the Hub as its own entry.
The [LiteLLM guide](./litellm.mdx) shows the request.

## Delete a Skill

Deleting a Skill removes it from the LiteLLM server for everyone who uses that server. The app asks you to confirm.

## What to expect in chats

- With a Skill on, LiteLLM sends the reply when it is complete, so you do not see the text arrive word by word.
- Files that a Skill creates are attached to the reply.
