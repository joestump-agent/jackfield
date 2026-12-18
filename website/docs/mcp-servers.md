---
title: MCP servers
description: Connect Jackfield to MCP servers directly or through LiteLLM, and choose what each tool may do.
---

MCP (Model Context Protocol) servers give models tools, such as searching your code host, reading a database or controlling your home. Run them next to the rest of your stack. You need a model that supports tool calling.

There are two ways to add them, and you can use both:

- **Personal MCP servers.** Jackfield connects to the server directly. You do not need LiteLLM.
- **LiteLLM MCP servers.** You set them up on your LiteLLM server, and Jackfield finds them there.

## Add a personal MCP server

1. Open **Settings → Tools → MCP Servers**, find **Personal MCPs** and choose **Add Server**.
2. Enter a name and the server URL.
3. Pick a transport. **Auto** works for most servers. It tries Streamable HTTP first, then the older HTTP + SSE.
4. Pick how to sign in:
   - **None** for a server with no sign-in.
   - **Bearer Token** to paste a token.
   - **OAuth** to sign in on the server's own page. The server must support automatic client registration.
5. Choose **Test Connection**, then **Save**.

Jackfield connects over HTTP, so a server that only speaks stdio needs an HTTP transport or a bridge in front of it.

Tokens and OAuth sign-ins are kept in the Keychain on that device. If iCloud sync is on, the server's name, address and settings sync to your other devices, but you sign in again on each one.

### Example: read web pages with Firecrawl

Web search gives a model links and short extracts. To let it read a whole page, add a server that fetches pages. If you [host Firecrawl](https://docs.firecrawl.dev/contributing/self-host), its MCP server can point at your copy:

```bash
docker run -d --name firecrawl-mcp -p 3000:3000 \
  -e HTTP_STREAMABLE_SERVER=true \
  -e FIRECRAWL_API_URL=http://your-firecrawl-server:3002 \
  -e FIRECRAWL_MCP_ALLOWED_HOSTS=your-server \
  ghcr.io/firecrawl/firecrawl-mcp-server:latest
```

Set `FIRECRAWL_MCP_ALLOWED_HOSTS` to the name or IP address you will enter in the app, or the server answers `403`. Then add `http://your-server:3000/mcp` in **Personal MCPs**.

Neither Firecrawl nor its MCP server asks for a sign-in in this setup, so keep both on your own network. Firecrawl can open any address it can reach, and that may include other machines on that network. Leave its tools on **Ask Every Time**, and check the address before you allow a request.

## Use servers from LiteLLM

Set up the servers in your LiteLLM configuration. In Jackfield, open **Settings → Tools → MCP Servers** and choose **Load Available Tools**.

## Choose what tools may do

Select a server to turn its tools on or off. Each tool also has a permission:

| Permission | What happens |
| --- | --- |
| **Ask Every Time** | The app asks you before each use. This is the default. |
| **Always Allow** | The model can use the tool without asking. |
| **Deny** | The tool is blocked. |

Tools can read, change or delete data, and some cost money. Use **Always Allow** only for tools you trust. If a tool's description or inputs change on the server, the app asks you again.

While a model works, each round appears in the chat as a card with a row per tool call. A row shows the title that the server gives the tool, or its name, and opens to show the arguments and result. Jackfield also has [built-in tools](./built-in-tools.mdx) that use the same permissions.

## Tool search

Many tools can fill up the space a model has for your chat. Jackfield does not send the full list. It gives the model one search function, `search_mcp_tools`, and the model uses it to find the tools it needs.

The search runs in the app and covers only the tools you turned on. Finding a tool does not give the model permission to use it.
