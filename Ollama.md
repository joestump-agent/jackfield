# Connect Jackfield to Ollama

[Ollama](https://ollama.com) runs open models on your own hardware. It is the shortest way to a working stack: one container, on a
CPU or an NVIDIA graphics card, with Jackfield connected straight to it.

> [!IMPORTANT]
> In Jackfield, enter the server address with `/v1` at the end, for example `http://your-server:11434/v1`. The app does not add it
> for you. If LiteLLM sits in front of Ollama, enter the LiteLLM address instead, without `/v1`.

## 1. Describe the container

Save one of these as `docker-compose.yml`. For a computer without an NVIDIA card:

```yaml
services:
  ollama:
    image: ollama/ollama:latest
    container_name: ollama
    ports:
      - "11434:11434"
    volumes:
      - ${OLLAMA_DATA}:/root/.ollama
    environment:
      - OLLAMA_HOST=${OLLAMA_HOST}
      - OLLAMA_MODELS=${OLLAMA_MODELS}
      - OLLAMA_KEEP_ALIVE=${OLLAMA_KEEP_ALIVE}
      - OLLAMA_MAX_LOADED_MODELS=${OLLAMA_MAX_LOADED_MODELS}
      - OLLAMA_NUM_PARALLEL=${OLLAMA_NUM_PARALLEL}
      - OLLAMA_MAX_QUEUE=${OLLAMA_MAX_QUEUE}
      - OLLAMA_FLASH_ATTENTION=${OLLAMA_FLASH_ATTENTION}
    restart: unless-stopped
```

For a computer with one:

```yaml
services:
  ollama:
    image: ollama/ollama:latest
    container_name: ollama
    ports:
      - "11434:11434"
    volumes:
      - ${OLLAMA_DATA}:/root/.ollama
    environment:
      - OLLAMA_HOST=${OLLAMA_HOST}
      - OLLAMA_MODELS=${OLLAMA_MODELS}
      - OLLAMA_KEEP_ALIVE=${OLLAMA_KEEP_ALIVE}
      - OLLAMA_MAX_LOADED_MODELS=${OLLAMA_MAX_LOADED_MODELS}
      - OLLAMA_NUM_PARALLEL=${OLLAMA_NUM_PARALLEL}
      - OLLAMA_MAX_QUEUE=${OLLAMA_MAX_QUEUE}
      - OLLAMA_FLASH_ATTENTION=${OLLAMA_FLASH_ATTENTION}
      - NVIDIA_VISIBLE_DEVICES=${NVIDIA_VISIBLE_DEVICES}
      - NVIDIA_DRIVER_CAPABILITIES=${NVIDIA_DRIVER_CAPABILITIES}
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: all
              capabilities: [gpu]
    restart: unless-stopped
```

## 2. Choose the settings

Save this as `.env` in the same folder:

```env
OLLAMA_DATA=/opt/docker/ollama
OLLAMA_HOST=0.0.0.0:11434
OLLAMA_MODELS=/root/.ollama/models
OLLAMA_KEEP_ALIVE=24h
OLLAMA_MAX_LOADED_MODELS=1
OLLAMA_NUM_PARALLEL=1
OLLAMA_MAX_QUEUE=32
OLLAMA_FLASH_ATTENTION=1
NVIDIA_VISIBLE_DEVICES=all
NVIDIA_DRIVER_CAPABILITIES=compute,utility
```

Two values are worth a look. `OLLAMA_KEEP_ALIVE` is how long a model stays in memory after its last answer, and
`OLLAMA_MAX_LOADED_MODELS` is how many can be loaded at once. Raise the second only if you have memory to spare.

## 3. Start it and get a model

Make the data folder:

```bash
sudo mkdir -p /opt/docker/ollama
sudo chown -R 1000:1000 /opt/docker/ollama
sudo chmod -R 755 /opt/docker/ollama
```

Then run `docker compose up -d`. Pick a model from the [Ollama library](https://ollama.com/search) and use its name in place of
`MODEL`. These commands list, run and remove models. The first run also downloads the model.

```bash
docker exec -it ollama ollama list
docker exec -it ollama ollama run MODEL
docker exec -it ollama ollama rm MODEL
```

## 4. Check the line

These are the two addresses that Jackfield uses most:

```bash
curl http://localhost:11434/v1/models

curl http://localhost:11434/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d '{
    "model": "MODEL",
    "messages": [{"role": "user", "content": "Hello"}],
    "stream": false
  }'
```

If both answer, open Jackfield, go to **Settings → Server**, enter the address with `/v1` and test the connection.

## What works without LiteLLM

Chat works, and so do images and tools when the model supports them. Jackfield asks Ollama what each model can do through its
`/api/show` address.

Personal MCP servers work too, because Jackfield connects to them itself.

Web search, Skills, Memory Cloud and cost estimates go through LiteLLM. When you want those, put
[LiteLLM](https://github.com/joestump-agent/jackfield/blob/develop/LiteLLM.md) in front of Ollama. That guide also sets up SearXNG, so
you can search without an API key.

Speech also works without LiteLLM. Run a speech server with an OpenAI-compatible API, such as
[Speaches](https://speaches.ai), which serves Whisper and Kokoro. In Jackfield, open **Settings → Server** and fill in **Speech** with
the server address, which may end in `/v1`, a speech-to-text model and a text-to-speech model. Jackfield sends your recordings
and the text it reads aloud to that server. Without it, dictation uses Apple's speech recognition.

Ollama has no sign-in of its own. Anyone who can reach port 11434 can use it, so keep it on your own network or a VPN.
