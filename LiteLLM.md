# Connect Jackfield to LiteLLM

[LiteLLM](https://docs.litellm.ai) is a gateway: it puts everything in your AI stack behind one address. Jackfield talks to
LiteLLM, and LiteLLM passes each message to the right model, whether that is Ollama on the machine under your desk, vLLM on a
GPU server or a cloud provider.

This guide starts three containers with Docker Compose: LiteLLM, its Postgres database, and
[SearXNG](https://docs.searxng.org) for web search. None of them needs an account or an API key from anyone else. You bring at
least one model server. If you do not have one yet, start with the
[Ollama guide](https://github.com/joestump-agent/jackfield/blob/develop/Ollama.md).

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

  searxng:
    image: docker.io/searxng/searxng:latest
    container_name: searxng
    restart: unless-stopped
    environment:
      SEARXNG_SECRET: ${SEARXNG_SECRET}
    volumes:
      - /opt/docker/searxng/settings.yml:/etc/searxng/settings.yml:ro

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
    command: ["--config", "/app/config.yaml", "--port", "4000"]
```

LiteLLM is the only one with a published port. SearXNG and Postgres stay inside the Compose network.

The database stores virtual keys, spending records, Skills and Memory Cloud. If you need none of those, you can use the smaller
`litellm:main-stable` image without Postgres.

## 2. Set the secrets

Save this as `.env` in the same folder, and replace the values:

```env
LITELLM_MASTER_KEY=sk-your-master-key
POSTGRES_PASSWORD=your-postgres-password
DATABASE_URL=postgresql://litellm:your-postgres-password@litellm-db:5432/litellm
SEARXNG_SECRET=your-searxng-secret
```

`LITELLM_MASTER_KEY` is the admin password for your server, and it must start with `sk-`. `openssl rand -hex 32` makes a good
value for each secret. Keep `.env` private and out of version control.

## 3. Turn on SearXNG's JSON output

SearXNG only serves web pages by default, and LiteLLM needs JSON. Make the data folders:

```bash
sudo mkdir -p /opt/docker/litellm /opt/docker/searxng
sudo chown -R 1000:1000 /opt/docker/litellm
```

Then save this as `/opt/docker/searxng/settings.yml`:

```yaml
use_default_settings: true

server:
  limiter: false

search:
  formats:
    - html
    - json
```

The limiter blocks automated requests, so it has to be off here. That is safe while SearXNG has no published port.

## 4. List your models

Save this as `/opt/docker/litellm/config.yaml`, and keep the entries that match what you run. Each `model_name` is the name
that Jackfield shows.

```yaml
model_list:
  # Ollama
  - model_name: gemma4:12b
    litellm_params:
      model: ollama_chat/gemma4:12b
      api_base: http://your-ollama-server:11434

  # vLLM
  - model_name: qwen-vllm
    litellm_params:
      model: hosted_vllm/your-vllm-model
      api_base: http://your-vllm-server:8000/v1
    model_info:
      supports_function_calling: true
      max_input_tokens: 32768

  # LM Studio
  - model_name: qwen-lm-studio
    litellm_params:
      model: lm_studio/your-lm-studio-model
      api_base: http://your-lm-studio-server:1234/v1
      api_key: none
    model_info:
      supports_function_calling: true

search_tools:
  - search_tool_name: searxng
    litellm_params:
      search_provider: searxng
      api_base: http://searxng:8080

general_settings:
  master_key: os.environ/LITELLM_MASTER_KEY
  database_url: os.environ/DATABASE_URL

litellm_settings:
  drop_params: true
  modify_params: true
```

### Tell Jackfield what each model can do

Jackfield offers tools and pictures only to models that can use them, and it learns that from LiteLLM.

- **Ollama:** use the `ollama_chat/` prefix. With `ollama/`, Jackfield does not offer tools. The app also asks Ollama what each
  model can do, straight from your device, so set `api_base` to an address that your phone can reach too. If it cannot be one,
  add a `model_info` block as below.
- **Everything else:** LiteLLM does not know your own models, so say it in `model_info`. `supports_function_calling` turns on
  tools, web search and MCP, `supports_vision` turns on pictures, and `max_input_tokens` sets the size of the context window.
- **vLLM:** for tools, vLLM itself must run with `--enable-auto-tool-choice` and a `--tool-call-parser` that fits the model.

Use the prefix made for your server when there is one. Jackfield lists `ollama_chat/`, `hosted_vllm/` and `lm_studio/` models
under **Local**. Models that use the general `openai/` prefix work, but they appear under **Cloud** with the OpenAI logo, even
when they run at home.

You can also correct a model in the app: open it in **Models**, turn off **Automatic capabilities** and choose them yourself.

### Add speech

Any speech server with an OpenAI-compatible API can handle dictation and reading aloud. This example uses
[Speaches](https://speaches.ai), which runs Whisper and Kokoro. Set `mode`, because that is how Jackfield finds the model through
LiteLLM:

```yaml
  - model_name: whisper
    litellm_params:
      model: openai/Systran/faster-whisper-small
      api_base: http://your-speech-server:8000/v1
      api_key: none
    model_info:
      mode: audio_transcription

  - model_name: kokoro
    litellm_params:
      model: openai/speaches-ai/Kokoro-82M-v1.0-ONNX
      api_base: http://your-speech-server:8000/v1
      api_key: none
    model_info:
      mode: audio_speech
```

Add both to `model_list`.

You can also connect Jackfield to the speech server directly, without LiteLLM. Open **Settings** and fill in **Speech** with its
address, which may end in `/v1`, a speech-to-text model and a text-to-speech model. Jackfield then sends your recordings and the
text it reads aloud to that server, and the two models above are no longer needed in `model_list`.

## 5. Start it and check the line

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

Does search work?

```bash
curl http://localhost:4000/v1/search/searxng \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-your-master-key" \
  -d '{"query": "telephone switchboard history"}'
```

If they all work, open Jackfield, go to **Settings**, enter the address and your key, then test the connection. For search, find
**Web Search** in **Settings**, choose **Load Available Tools** and pick `searxng`.

LiteLLM also has an admin page at `/ui` on the same address.

## Reach it from outside your home

Jackfield connects to whatever address you enter, so the usual choices work: a VPN such as WireGuard or Tailscale, or a reverse
proxy with HTTPS. Plain `http://` sends your key and your messages unencrypted, so keep it to your own network or a VPN.

The master key can change everything on the server. For a phone, or for someone else in the house, make a virtual key on the
`/ui` page and enter that instead. The list of
[addresses Jackfield uses](#which-addresses-jackfield-uses) shows what the key has to reach.

## Add cloud providers

This step is optional. A cloud model sits next to your local ones in the same list, and the messages you send to it leave your
network. Add the key to `.env`, pass it to the `litellm` container under `environment`, and add the model to `model_list`:

```yaml
  - model_name: deepseek-v4-pro
    litellm_params:
      model: deepseek/deepseek-v4-pro
      api_key: os.environ/DEEPSEEK_API_KEY

  - model_name: gpt-5.6-sol
    litellm_params:
      model: openai/gpt-5.6-sol
      api_key: os.environ/OPENAI_API_KEY

  - model_name: gpt-image-2
    litellm_params:
      model: openai/gpt-image-2
      api_key: os.environ/OPENAI_API_KEY
```

OpenAI's reasoning models may need the Responses API. To send one model there, write `openai/responses/` in place of `openai/`.
Avoid the global `route_all_chat_openai_to_responses` setting if you also use `openai/` for your own servers, because it
applies to those as well and many of them only have `/chat/completions`.

LiteLLM has a [list of providers](https://docs.litellm.ai/docs/providers). It can also use a
[search API](https://docs.litellm.ai/docs/search) such as Brave or Linkup in place of SearXNG, as another entry in
`search_tools`.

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
    "model": "qwen-vllm",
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

To use a Hub Skill in your chats, open it and choose **Install Skill**. Jackfield downloads the Skill's files from the Hub
and adds them to the Skills on your server. Then turn the Skill on in **Manage Skills**. LiteLLM counts an install as a
download.

These are the calls behind it:

```bash
# List hub skills with search, tag, sort, and offset pagination
curl "http://localhost:4000/skill-hub/skills?query=pdf&tag=documents&sort_by=download_count&sort_order=desc&offset=0&limit=50" \
  -H "Authorization: Bearer sk-your-master-key"

# Read one skill's SKILL.md
curl "http://localhost:4000/skill-hub/skills/pdf-summarizer/content" \
  -H "Authorization: Bearer sk-your-master-key"

# Download one skill's files as a .zip, which Install then uploads to /v1/skills
curl -o pdf-summarizer.zip "http://localhost:4000/skill-hub/skills/pdf-summarizer/archive" \
  -H "Authorization: Bearer sk-your-master-key"
```

You can sort by `name`, `created_at`, `updated_at`, `download_count`, `created_by`, `published_by`, `approved_by` or
`security_scan_passed`. The reply holds `skills`, `count`, `next_offset`, and `tags`, the full list of tags to filter by.

#### Repositories with several Skills

A Hub entry holds one Skill. LiteLLM imports one Skill for each request, and answers with error 422 when a repository has
more than one `SKILL.md` and the request does not say which one to take.

Jackfield can publish all of them for you. In the Skill Hub, choose **Import from Repository**, enter the repository's
address, and choose **Find Skills**. Jackfield downloads the repository straight from GitHub, GitLab, Gitea or Forgejo,
not through LiteLLM, and lists every folder that holds a `SKILL.md`. Pick the Skills you want and choose **Publish**.
Jackfield uploads each folder on its own:

```bash
# One Skill folder, zipped with SKILL.md at the root of the archive
curl -X POST "http://localhost:4000/skill-hub/skills/upload" \
  -H "Authorization: Bearer sk-your-master-key" \
  -F "file=@pdf-summarizer.zip"
```

- For a private repository, enter a read-only access token. Jackfield sends it only to the Git host, for that one
  download, and does not save it.
- For a host other than github.com or gitlab.com, choose whether it runs Gitea or Forgejo, GitLab, or GitHub Enterprise.
- A proxy admin key publishes right away. Other keys send each Skill to an admin for review.
- If the Hub already has a Skill with the same name, LiteLLM keeps the existing entry and Jackfield says so.
- Each `SKILL.md` needs a `name` of lowercase letters, digits and hyphens, and a `description` of up to 1,024 characters.
  Jackfield marks a Skill that breaks these rules or LiteLLM's size limits before you publish.

An uploaded entry does not record the repository it came from. To keep that link, so an admin can refresh the entry from
the repository later, import each folder through LiteLLM instead, and name the folder in `path`:

```bash
curl -X POST "http://localhost:4000/skill-hub/skills/import" \
  -H "Authorization: Bearer sk-your-master-key" \
  -H "Content-Type: application/json" \
  -d '{"url": "https://github.com/your-name/your-skills", "path": "skills/pdf-summarizer"}'
```

LiteLLM's import reads repositories on GitHub and GitLab. An entry that only points to a repository has no files of its
own, so Jackfield shows where it points and offers **Import Skills from This Repository** instead of **Install Skill**.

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
| Skill Hub | `/skill-hub/skills`, `/skill-hub/skills/{name}`, `/skill-hub/skills/{name}/content`, `/skill-hub/skills/{name}/archive` and `/skill-hub/skills/upload` |
| Memory Cloud | `/v1/memory`, `/v1/memory/{key}` and, for your username, `/v2/user/info` |
| Speech and web search | Paths under `/v1/` |

## Read more

- [Deploy LiteLLM](https://docs.litellm.ai/docs/proxy/deploy)
- [LiteLLM configuration](https://docs.litellm.ai/docs/proxy/configs)
- [LiteLLM on GitHub](https://github.com/BerriAI/litellm)
