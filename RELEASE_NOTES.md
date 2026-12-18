### Added
- Selecting a voice in Text to Speech now auditions it: a short localized snippet is synthesized with that voice and played right away, and a speaker indicator appears next to the Voice label while the preview plays.
- MCP servers now show their icon when the server's name matches one on Simple Icons or selfh.st Icons, in Settings and in the chat's MCP server list.
- Personal MCP servers can choose the icon set, set a different icon name, or turn the icon off.
- MCP tool calls now show the server's icon in the chat activity feed and in the approval sheet, in place of the generic tool symbol.
- An agent's chat list now deletes a chat when you swipe its row and confirm, which also ends any turn still running in it, and offers Stop on a chat the agent is still working in or waiting for an answer from.
- The `KagentRepository` protocol gains `deleteSession(id:)`, with a default that fails as unimplemented, and `KagentActiveSession` carries the ids of the unfinished tasks its session holds.
- An agent chat shows a reply's tokens per second, like any chat: the time is the span from when the kagent server created the turn to when it reported the turn's tokens.

### Fixed
- A kagent chat no longer waits out a dropped reply stream in silence: when a reply streaming while the app is in the foreground stops delivering events, the chat asks the server about the run within about a minute and, when the run moved on without the stream saying so, attaches to it again and shows the rest of the reply.
- A kagent chat now catches up with its run when the Mac wakes from sleep or the network path changes (Wi-Fi to cellular, a VPN going up or down), not only when the app returns from the background.
- A kagent message sent while its session is still settling, or not ready, is retried for a bounded time under the same message id; when the server still refuses, the text returns to the composer and the transcript drops the row instead of showing an unsent message as sent.
