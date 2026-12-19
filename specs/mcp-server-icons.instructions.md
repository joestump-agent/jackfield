---
description: "Contract for matching MCP server names to brand icons from Simple Icons and selfh.st Icons, and for the icon settings stored on personal MCP servers."
applyTo: "openclient-llm/Shared/Core/{Models/MCPServerIcon*,Utils/SVGPathParser,Managers/MCPServerIconLoader,Views/MCPServerIconView}.swift"
---

# MCP Server Icons

## Matching

- An MCP server shows a brand icon when its name matches an icon on [Simple Icons](https://simpleicons.org) or
  [selfh.st Icons](https://selfh.st/icons). The name is trimmed, lowercased, and whitespace-collapsed; matching is by
  lowercased name only, with no fuzzy search, remote search, or bundled icon catalog.
- Try two spellings per name: spaces removed and spaces replaced by hyphens, because the two libraries spell the same
  brand differently. Deduplicate them and try them most likely first.
- Every server resolves through `MCPServerIconReference`. LiteLLM-discovered servers always use the automatic source and
  their sanitized display name. Personal servers use `MCPServerConfiguration.iconReference`.
- When no icon matches, keep the generic server symbol. Never show a broken or placeholder image for a miss.

## Sources And Order

- `automatic` tries Simple Icons, then selfh.st Icons. An explicit source tries only that library. `off` resolves nothing.
- Simple Icons supplies monochrome SVG that is parsed by `SVGPathParser` into path outlines and tinted with the
  surrounding foreground style. selfh.st Icons supplies PNG that keeps its brand colors. No other format, library, or
  host may be added here without updating the security specification.

## Personal MCP Server Settings

- The server editor exposes the icon source and an optional icon name. An empty icon name means "use the server name".
- An icon name may contain only letters, digits, spaces, and hyphens; anything else is rejected on save with an error,
  and the stored name is the normalized lowercased form.
- Icon settings are not credentials: they are stored with the rest of the server configuration and sync with it. A
  configuration without the icon fields decodes as `automatic` with no icon name, and an unknown source decodes as
  `automatic`.

## Loading

- `MCPServerIconLoader` is the only component that downloads icons. It shares nothing with the LiteLLM server session:
  no cookies, server headers, or credentials. See `security.instructions.md` for the network rules.
- Cache the outcome, including a miss, for the lifetime of the process, and share one download between concurrent
  requests for the same reference. Cancellation must not be recorded as a miss.
- Views load through `.task(id:)` and fall back to the system symbol while loading. The icon is decorative and hidden
  from accessibility; the server name beside it carries the meaning.
- A tool call shows its server's icon too, in place of the generic tool symbol: each row of the activity feed and the
  server line of the approval sheet. `MCPServerInfo` carries a personal server's icon source and name so
  `MCPToolInfo.serverIconReference` follows the tool through discovery, `MCPTool`, the authorization request, and the
  call's display state. Built-ins and tools whose server is no longer discovered have no icon reference and keep their
  system symbol.
