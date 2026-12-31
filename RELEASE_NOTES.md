### Added
- Model chats can work with the saved A2A agents: the model lists them, sends one a message, checks on a task and cancels
  it, and each call asks for permission first; an agent's own questions open in the question sheet.
- Coding chats in the direct-download Mac app tell the model the folder, macOS version, shell, date, git branch and
  whether files have uncommitted changes with every turn, so it no longer has to ask or look them up.
- A folder attached for the coding tools sends its `CLAUDE.md` as project instructions when it has no `AGENTS.md`.
- Model chats warn the model and show a notice in the transcript when an agent turn has used 75% and 90% of its rounds or
  tool calls, or has little active time left, and a turn that a budget stops or cuts short says which one.
- Backup export and import show their progress and can be cancelled.

### Changed
- A standard agent turn runs on a budget of 25 rounds and 50 tool calls, up from 15 and 20; the coding budget is
  unchanged.
- MCP tools the model finds in a chat stay available on its later turns, so it no longer has to search for them again.
- Long agent turns shorten old tool results and summarize earlier rounds instead of failing when they outgrow the model's
  context window.
- The app is ready for typing right after launch, also with a large history.
- A saved chat opens at once instead of waiting for the server's model list, and the composer says why when a message
  cannot be sent yet.
- Pinning, renaming, tagging and deleting a chat show in the history at once instead of after the save.
- Searching the chat history no longer holds up typing: chats are searched in the background once the typing pauses, and
  the list keeps the last results until the new ones are in.
- Streaming a reply redraws only that reply, so typing and scrolling stay smooth in long model and agent chats.
- Code blocks are colored in the background, so chats with a lot of code open and scroll without a hitch.
- Photos in a chat load as small thumbnails in the background, so chats with many photos open faster and use much less
  memory.
- Saving, pinning, renaming and deleting a chat no longer slow down as the library grows, and a damaged chat no longer
  stops other chats from being saved.
- The history reloads once when several chats change together, updates only the changed chat after a reply, and reads far
  less from disk in large libraries.
- Long chats with many tool calls do less work while a reply streams, and agent turns with tools no longer pause between
  rounds to save the chat.

### Fixed
- Streamed replies, complete replies, generated images, and large model and tool lists are read and decoded in the
  background, so the app no longer stutters when they arrive.
- Scrolling, typing and Settings no longer slow down because the app reads the same credentials and agent sign-ins from
  the Keychain again and again.
- Sending a message or running tools in a chat with photos or documents no longer freezes the app while they are
  prepared, and each attachment is prepared once per reply.
- Agent chats no longer open on a spinner: saved messages stay on screen while the chat updates, and can be read offline.
- Opening an agent chat with a long history no longer freezes the app, and no longer rewrites its saved copy when nothing
  changed.
- Signing out of or removing an agent no longer freezes the app while its sign-in provider answers.
- Exporting and importing a backup no longer freezes the app.
- An edit made right before switching chats is always saved.
- Typing no longer hitches when a draft is saved, even while iCloud is syncing.
- Opening the drawer, searching the history and finishing a turn no longer rebuild the open chat's state in the
  background, and memory no longer grows with each of them.
