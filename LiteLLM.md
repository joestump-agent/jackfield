# Running LiteLLM with Docker

This guide shows how to self-host [LiteLLM](https://docs.litellm.ai) as an OpenAI-compatible proxy using Docker Compose so you can use it as a backend with Jackfield. It covers the full stack: Postgres for persistence, a reference `config.yaml` with both local (Ollama) and cloud models, and common operational commands.

Configure Jackfield with the proxy root, for example `http://your-server:4000`, not
`http://your-server:4000/v1`. Jackfield appends endpoint paths verbatim: core requests use `/models`,
`/model/info`, and `/chat/completions`; audio and search requests use their explicit `/v1/...` paths.

## Reference

- https://docs.litellm.ai/docs/proxy/deploy
- https://docs.litellm.ai/docs/proxy/configs
- https://github.com/BerriAI/litellm

## docker-compose.yml

```yaml
services:
  litellm-db:
    image: postgres:16-alpine
    container_name: litellm-db
    restart: unless-stopped
    environment:
      POSTGRES_USER: litellm
      POSTGRES_PASSWORD: ${POSTGRES_PASSWORD}
      POSTGRES_DB: litellm
    volumes:
      - /opt/docker/litellm/pgdata:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U litellm -d litellm"]
      interval: 10s
      timeout: 5s
      retries: 5

  litellm:
    image: docker.litellm.ai/berriai/litellm-database:main-stable
    container_name: litellm
    restart: unless-stopped
    depends_on:
      litellm-db:
        condition: service_healthy
    volumes:
      - /opt/docker/litellm/config.yaml:/app/config.yaml
    ports:
      - "4000:4000"
    environment:
      LITELLM_MASTER_KEY: ${LITELLM_MASTER_KEY}
      DATABASE_URL: ${DATABASE_URL}
      OPENAI_API_KEY: ${OPENAI_API_KEY}
      ANTHROPIC_API_KEY: ${ANTHROPIC_API_KEY}
      GOOGLE_API_KEY: ${GOOGLE_API_KEY}
      DEEPSEEK_API_KEY: ${DEEPSEEK_API_KEY}
      FIRECRAWL_API_KEY: ${FIRECRAWL_API_KEY}
      BRAVE_API_KEY: ${BRAVE_API_KEY}
    command: ["--config", "/app/config.yaml", "--port", "4000"]
    extra_hosts:
      - "host.docker.internal:host-gateway"
```

## Reference .env

```env
LITELLM_MASTER_KEY=sk-your-master-key
POSTGRES_PASSWORD=your-postgres-password
DATABASE_URL=postgresql://litellm:your-postgres-password@litellm-db:5432/litellm
OPENAI_API_KEY=your-openai-api-key
ANTHROPIC_API_KEY=your-anthropic-api-key
GOOGLE_API_KEY=your-google-api-key
DEEPSEEK_API_KEY=your-deepseek-api-key
FIRECRAWL_API_KEY=your-firecrawl-api-key
BRAVE_API_KEY=your-brave-api-key
```

## Reference config.yaml

Create at `/opt/docker/litellm/config.yaml`:

```yaml
model_list:
  # Ollama — Google
  - model_name: gemma4:12b
    litellm_params:
      model: ollama_chat/gemma4:12b
      api_base: http://your_ollama_ip_server:11434

  # DeepSeek
  - model_name: deepseek-v4-flash
    litellm_params:
      model: deepseek/deepseek-v4-flash
      api_key: os.environ/DEEPSEEK_API_KEY

  - model_name: deepseek-v4-pro
    litellm_params:
      model: deepseek/deepseek-v4-pro
      api_key: os.environ/DEEPSEEK_API_KEY

  # OpenAI
  - model_name: gpt-5.6-sol
    litellm_params:
      model: openai/gpt-5.6-sol
      api_key: os.environ/OPENAI_API_KEY

  - model_name: gpt-5.6-terra
    litellm_params:
      model: openai/gpt-5.6-terra
      api_key: os.environ/OPENAI_API_KEY

  - model_name: gpt-5.6-luna
    litellm_params:
      model: openai/gpt-5.6-luna
      api_key: os.environ/OPENAI_API_KEY

  - model_name: tts-1
    litellm_params:
      model: openai/tts-1
      api_key: os.environ/OPENAI_API_KEY

  - model_name: gpt-4o-mini-transcribe
    litellm_params:
      model: openai/gpt-4o-mini-transcribe
      api_key: os.environ/OPENAI_API_KEY

  - model_name: gpt-image-2
    litellm_params:
      model: openai/gpt-image-2
      api_key: os.environ/OPENAI_API_KEY

search_tools:
  - search_tool_name: brave-search
    litellm_params:
      search_provider: brave
      api_key: os.environ/BRAVE_API_KEY

  - search_tool_name: firecrawl-search
    litellm_params:
      search_provider: firecrawl
      api_key: os.environ/FIRECRAWL_API_KEY

  - search_tool_name: linkup-search
    litellm_params:
      search_provider: linkup
      api_key: os.environ/LINKUP_API_KEY

general_settings:
  master_key: os.environ/LITELLM_MASTER_KEY
  database_url: os.environ/DATABASE_URL

litellm_settings:
  drop_params: true
  modify_params: true
  route_all_chat_openai_to_responses: true
```

## Operational notes

Prepare the data directory:

```bash
sudo mkdir -p /opt/docker/litellm
sudo chown -R 1000:1000 /opt/docker/litellm
```

Create the configuration file:

```bash
sudo nano /opt/docker/litellm/config.yaml
```

Start the service:

```bash
docker compose up -d
```

Verify the proxy is running:

```bash
curl http://localhost:4000/health/readiness
```

List available models:

```bash
curl http://localhost:4000/models \
  -H "Authorization: Bearer sk-your-master-key"
```

Test a chat completion against a local model:

```bash
curl http://localhost:4000/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-your-master-key" \
  -d '{
    "model": "qwen3:14b",
    "messages": [{"role": "user", "content": "Hello"}]
  }'
```

Internal DNS (e.g. Pi-hole):

- `litellm.yourdomain.com` → `192.168.x.x`

## Skills

Skills are folders containing a `SKILL.md` that LiteLLM stores in its database and injects into chats. The
LiteLLM-hosted registry requires a database-backed server, which the reference stack above already provides
(`DATABASE_URL` + the `litellm-db` service). Skill IDs are prefixed `litellm_skill_`.

Jackfield manages skills from Settings → Skills → Manage Skills: load the registry, upload a skill as a `.zip` (the
archive must contain a single top-level folder with `SKILL.md` at its root), enable or disable individual skills, and
delete them. Enabled skills ride along on every chat completion as a `container` payload:

```bash
curl http://localhost:4000/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-your-master-key" \
  -d '{
    "model": "gpt-5.6-sol",
    "messages": [{"role": "user", "content": "Summarize the attached PDF"}],
    "container": {"skills": [{"skill_id": "litellm_skill_abc123"}]}
  }'
```

LiteLLM converts each enabled skill into a tool, injects its `SKILL.md` into the system prompt, and executes any
sandboxed code server-side. The sandbox loop only runs on complete responses, so Jackfield requests skill-enabled
chats with `stream: false` and re-emits the result as chunks. Files the sandbox produces come back as
`_litellm_generated_files` on the completion and are attached to the message in Jackfield like generated images.

Direct API access (what Jackfield calls under the hood):

```bash
# List skills
curl "http://localhost:4000/v1/skills?beta=true&limit=100&custom_llm_provider=litellm_proxy" \
  -H "Authorization: Bearer sk-your-master-key"

# Upload a skill (zip with one top-level folder containing SKILL.md)
curl -X POST "http://localhost:4000/v1/skills?beta=true" \
  -H "Authorization: Bearer sk-your-master-key" \
  -F "display_title=PDF Summarizer" \
  -F "custom_llm_provider=litellm_proxy" \
  -F "files[]=@pdf-summarizer.zip"

# Delete a skill
curl -X DELETE "http://localhost:4000/v1/skills/litellm_skill_abc123?beta=true" \
  -H "Authorization: Bearer sk-your-master-key"
```

Optional server settings:

- `litellm_settings.skill_search_embedding_model` enables semantic ranking of the registry via
  `GET /v1/skills?custom_llm_provider=litellm_proxy&query=...&top_k=...`.
- `litellm.public_skills_index: true` additionally exposes the unauthenticated discovery endpoints
  (`/.well-known/agent-skills/index.json`, `/.well-known/skills/index.json`) and per-skill archive downloads.
- Sandboxed code execution (the `litellm_code_execution` tool LiteLLM adds when skills are present) runs through a
  Docker, Podman, or Kubernetes backend on the LiteLLM host.

## Memory

LiteLLM 1.83.14 and later store memories server-side in its database, which the reference stack above already
provides. Jackfield's Memory Cloud mirrors the local memory list into that store under a per-install namespace,
so memories follow you across devices and can be shared between teams bound to the same LiteLLM `user_id` or
`team_id`. Enable it from Settings → Server with "Sync memory to LiteLLM" once the server is detected as LiteLLM;
the toggle requires a virtual key with a user or team bound to it, otherwise LiteLLM rejects writes with `400`.
Team members can read a teammate's memories but not change them: LiteLLM answers `403` unless the key owns the row or
belongs to a team admin.

Each mirrored memory lives under the key `openclient:{namespace}:{itemId}`, where `itemId` is the local memory's
UUID and `{namespace}` is the value from Settings (an empty namespace falls back to `default`). Entries carry a
JSON `metadata` sidecar with the schema version, enable flag, source, and timestamps, because LiteLLM stores
`value` as opaque text:

```bash
# List the namespace (paginates at page_size, max 500)
curl "http://localhost:4000/v1/memory?key_prefix=openclient:home:&page=1&page_size=500" \
  -H "Authorization: Bearer sk-your-master-key"

# Read one entry
curl "http://localhost:4000/v1/memory/openclient:home:00000000-0000-0000-0000-000000000000" \
  -H "Authorization: Bearer sk-your-master-key"

# Create an entry (409 when the key already exists)
curl -X POST "http://localhost:4000/v1/memory" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-your-master-key" \
  -d '{
    "key": "openclient:home:00000000-0000-0000-0000-000000000000",
    "value": "Prefers concise responses.",
    "metadata": {"schema": 1, "enabled": true, "source": "user",
                 "createdAt": "2026-12-13T12:00:00Z", "updatedAt": "2026-12-13T12:00:00Z"}
  }'

# Upsert an entry
curl -X PUT "http://localhost:4000/v1/memory/openclient:home:00000000-0000-0000-0000-000000000000" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-your-master-key" \
  -d '{"value": "Prefers concise responses in English.", "metadata": {"schema": 1, "enabled": true, "source": "user"}}'

# Delete an entry (404 means already deleted)
curl -X DELETE "http://localhost:4000/v1/memory/openclient:home:00000000-0000-0000-0000-000000000000" \
  -H "Authorization: Bearer sk-your-master-key"
```

The local store stays the source of truth on the device. Enabling sync pulls the whole namespace and merges by
item id with the newer `updatedAt` winning; every add, update, and delete then pushes a delta. A push that fails keeps
the local change, and the next sync publishes it along with any delete made while sync was off. Each delete also
upserts a tombstone at `openclient:{namespace}:deleted:{itemId}` carrying the delete time, so devices that sync
later converge the same delete instead of resurrecting the item; reconciliation folds those tombstones into the
local deletion markers. Turning sync off stops pushing and leaves remote entries in place. `GET /v1/memory`
returning `404` marks the feature unavailable on that server.

## Notes

- `LITELLM_MASTER_KEY` must start with `sk-`. Generate one with:

```bash
echo "sk-$(openssl rand -hex 32)"
```

  It is used in the `Authorization` header for every API call:

```bash
Authorization: Bearer sk-xxxxxxxx...
```

Any client (app, n8n, curl, etc.) must include it to use LiteLLM.

- `host.docker.internal` resolves to the host IP via `extra_hosts`, required for LiteLLM to reach Ollama running on the host.
- The `litellm-database` image includes Postgres support for virtual keys and cost tracking. Use `litellm:main-stable` if you don't need a database.
- The admin dashboard is available at `https://litellm.yourdomain.com/ui`.
- Jackfield's basic model listing and chat work without `/model/info`; model metadata and capabilities are then best-effort.
- Image output is supported when a configured model/provider returns image data in chat-completion stream chunks.
  Jackfield does not call LiteLLM's dedicated image-generation endpoint.