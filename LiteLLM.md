# Connect Jackfield to LiteLLM

[LiteLLM](https://docs.litellm.ai) is a server that puts many AI providers behind one address. Jackfield talks to LiteLLM, and
LiteLLM passes each message to the right model, whether that is OpenAI, Anthropic or Ollama on a computer at home.

This guide sets it up with Docker Compose. You will create three files, start two containers (LiteLLM and its Postgres
database) and connect the app.

> [!IMPORTANT]
> In Jackfield, enter the server address without `/v1`, for example `http://your-server:4000`. The app adds the rest of each
> path itself.

## 1. Describe the containers

Save this as `docker-compose.yml`:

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
      LINKUP_API_KEY: ${LINKUP_API_KEY}
    command: ["--config", "/app/config.yaml", "--port", "4000"]
    extra_hosts:
      - "host.docker.internal:host-gateway"
```

The database stores virtual keys, spending records and Skills. If you need none of those, you can use the smaller
`litellm:main-stable` image without Postgres. The `extra_hosts` lines let LiteLLM reach Ollama when Ollama runs on the same
machine, at `http://host.docker.internal:11434`.

## 2. Add your keys

Save this as `.env` in the same folder, and replace the values. Remove the providers you do not use here, in
`docker-compose.yml` and in `config.yaml`.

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
LINKUP_API_KEY=your-linkup-api-key
```

`LITELLM_MASTER_KEY` is the password for your server, and it must start with `sk-`. This command makes a good one:

```bash
echo "sk-$(openssl rand -hex 32)"
```

Keep `.env` private and out of version control.

## 3. List your models

Make a folder for LiteLLM's data:

```bash
sudo mkdir -p /opt/docker/litellm
sudo chown -R 1000:1000 /opt/docker/litellm
```

Open a new configuration file in it:

```bash
sudo nano /opt/docker/litellm/config.yaml
```

Then paste this example and edit it. Each `model_name` is the name that Jackfield shows.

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

The `search_tools` part is optional. It adds web search, and you only need one provider.

## 4. Start it and check the line

```bash
docker compose up -d
```

Is the server ready?

```bash
curl http://localhost:4000/health/readiness
```

Which models does it offer?

```bash
curl http://localhost:4000/models \
  -H "Authorization: Bearer sk-your-master-key"
```

Does a model answer?

```bash
curl http://localhost:4000/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-your-master-key" \
  -d '{
    "model": "gemma4:12b",
    "messages": [{"role": "user", "content": "Hello"}]
  }'
```

If all three work, open Jackfield, go to **Settings**, enter the address and your key, then test the connection. Every app that
uses the server sends the key in the same way:

```bash
Authorization: Bearer sk-xxxxxxxx...
```

LiteLLM also has an admin page at `/ui` on the same address.

## Skills

A Skill is a folder with a `SKILL.md` file that teaches a model how to do a task. LiteLLM keeps Skills in its database, so the
setup above is ready for them.

Manage them in Jackfield under **Settings → Skills → Manage Skills**. You can load the list, turn each Skill on or off, delete one,
or upload a new one as a `.zip`. The archive must hold a single folder with `SKILL.md` directly inside it.

### What happens in a chat

1. Jackfield sends the IDs of the Skills you turned on with each message.
2. LiteLLM adds their instructions to the chat and offers each Skill to the model as a tool.
3. If a Skill has code, LiteLLM runs it in a sandbox on the server. This needs Docker, Podman or Kubernetes there.
4. Files that the code makes come back with the answer, and Jackfield attaches them to the message.

LiteLLM can only run that code on a complete answer. With a Skill on, Jackfield therefore asks for the whole answer at once
(`stream: false`), and you do not see it arrive word by word.

The request looks like this:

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

### Manage Skills from the command line

These are the same calls that Jackfield makes:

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

### Skill Hub

The Skill Hub is a catalog of the Skills in your LiteLLM database. It needs LiteLLM 1.115.0 or later, and adds search, tags,
sorting, download counts, and a choice between public and private Skills.

To look through it in Jackfield, open **Settings → Skills → Browse Skill Hub**. You can search, filter by tag, sort the list
and read a Skill's details and its `SKILL.md`. Browsing does not turn any Skill on or off in your chats.

These are the calls behind it:

```bash
# List hub skills with search, tag, sort, and offset pagination
curl "http://localhost:4000/skill-hub/skills?query=pdf&tag=documents&sort_by=download_count&sort_order=desc&offset=0&limit=50" \
  -H "Authorization: Bearer sk-your-master-key"

# Read one skill's SKILL.md
curl "http://localhost:4000/skill-hub/skills/pdf-summarizer/content" \
  -H "Authorization: Bearer sk-your-master-key"
```

You can sort by `name`, `created_at`, `updated_at`, `download_count`, `created_by`, `published_by`, `approved_by` or
`security_scan_passed`. The reply holds `skills`, `count`, `next_offset`, and `tags`, the full list of tags to filter by.

### Optional settings

| Setting | What it does |
|---|---|
| `litellm_settings.skill_search_embedding_model` | Lets you search Skills by meaning, with `GET /v1/skills?custom_llm_provider=litellm_proxy&query=...&top_k=...`. |
| `litellm.public_skills_index: true` | Publishes the list of Skills and their archives at `/.well-known/agent-skills/index.json` and `/.well-known/skills/index.json`. Anyone who can reach the server can read them without a key. |

## Memory Cloud

Memory Cloud copies the memories in Jackfield to your server, so your other devices can use them. It needs LiteLLM 1.83.14 or
later, and the database from the setup above.

In **Settings → Memory Cloud**, choose a namespace and turn on **Sync memory to LiteLLM**. The namespace is the name your memories
are stored under, so use the same one on all your devices. Jackfield fills in your LiteLLM username if your key may read it. To
let it, add `/v2/user/info` to the key's **Allowed Routes**, or type a name yourself. To change the name later, turn sync off first.

Your key must belong to a user or a team, or LiteLLM refuses new memories with `400`.

Jackfield syncs when you open it and every five minutes while it stays open. If you switch to another server, sync turns off, so
your memories do not go there until you turn it on again.

If Jackfield says that your key is not allowed to use the memory API, add `/v1/memory` to the key's **Allowed Routes** in LiteLLM
and keep the routes already listed. A key limited to LLM API routes, with `llm_api_routes`, does not include it.

### Sharing with a team

People on the same LiteLLM team see each other's memories when they use the same namespace. Memories from a teammate have a
**Teammate** label, and only their owner can change or delete them.

If one memory cannot be synced, Jackfield says why below that memory and continues with the others.

### How memories are stored

Each memory has the key `openclient:{namespace}:{itemId}`. The namespace is the name you choose in Settings, with
hyphens in place of spaces, colons and slashes. LiteLLM stores the memory as plain text, so Jackfield keeps its on or off state, its source and its dates in
`metadata`.

These are the calls behind it:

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

### How sync works

- Your device keeps its own copy. When you turn sync on, Jackfield loads the namespace and merges it with that copy. If a memory
  differs, the newer one wins.
- After that, each memory you add, change or delete is sent on its own. If sending fails, your change stays on the device and the
  next sync sends it.
- A delete also leaves a marker at `openclient:{namespace}:deleted:{itemId}` with the time of the delete. It stops another device
  from bringing the memory back.
- Turning sync off leaves the memories on the server.

## Which addresses Jackfield uses

This helps when a proxy or firewall sits in front of your server.

| Feature | Path |
|---|---|
| Model list | `/models` |
| Model details and prices | `/model/info`. Chat works without it, with less detail about each model. |
| Chat, including models that answer with images | `/chat/completions` |
| Models made only for images | `/images/generations` and `/images/edits` |
| Skill Hub | `/skill-hub/skills`, `/skill-hub/skills/{name}` and `/skill-hub/skills/{name}/content` |
| Memory Cloud | `/v1/memory`, `/v1/memory/{key}` and, for your username, `/v2/user/info` |
| Speech and web search | Paths under `/v1/` |

## Read more

- [Deploy LiteLLM](https://docs.litellm.ai/docs/proxy/deploy)
- [LiteLLM configuration](https://docs.litellm.ai/docs/proxy/configs)
- [LiteLLM on GitHub](https://github.com/BerriAI/litellm)
