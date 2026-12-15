---
description: "Use when writing or editing text that people read: the app's onboarding, the README, guides, the website, repository descriptions and release notes."
applyTo: "{README.md,CONTRIBUTING.md,LiteLLM.md,Ollama.md,website/**}"
---

# Brand And Voice

Jackfield has its own name, words and look. It is a modified version of OpenClient, and the code says so, but it must not
read like OpenClient or borrow its marketing.

## Who we write for

Jackfield is for people who host their own AI stack: a gateway, models, search and tools on machines they run. Write to
that reader.

- Assume they have used Docker Compose, know what a port and a reverse proxy are, and can read a config file. Do not
  explain those. Explain what is particular to Jackfield: the address it expects, the calls it makes, what it needs.
- Start with the self-hosted choice. SearXNG comes before a search API with a key, and a model on their hardware comes
  before a cloud one.
- Cloud providers are a normal part of many setups, so cover them, after the self-hosted choice and marked as optional. Do
  not look down on them.
- Name real software (vLLM, SearXNG, Firecrawl) where a generic word would be vague. Name only what a reader can connect
  today, and say whether it connects to Jackfield directly or through LiteLLM.
- Show a working config, an address or a `curl` check in preference to a description of one.

## Fixed text

| Use | Text |
|---|---|
| Name | Jackfield |
| Tagline | Patch through to the model you want. |
| One sentence | Jackfield is a chat app for iPhone, iPad and Mac that connects to the AI stack you host. |
| Name story | A jackfield is a panel of sockets for connecting one telephone line to another. |

Write the tagline in sentence case with a full stop, and use it once per page. In other languages, translate its
meaning (connect to the model you want) and not the telephone idiom.

## Words

| Word | Use it for |
|---|---|
| Stack | Everything the reader runs: gateway, models, search and tools |
| Server | The one address entered in Jackfield |
| Gateway | LiteLLM, when it stands in front of other services |
| Self-hosted | Software the reader runs. It does not mean local or private: a self-hosted gateway can call a cloud provider |
| Local | A model that runs on the reader's hardware |

## Voice

- Sound like a good switchboard operator: calm, brief and helpful. Say what connects to what, then what to do next.
- Use plain, short English. Technical words are fine when they are the exact ones. Skip marketing words.
- Say what a person can do, not what the software "supports" or "leverages".
- Be exact about limits. If something needs a certain device, server or model, say it in the same place.
- Be exact about where data goes. Say that messages go to the reader's server, and that the server may pass them on. Never
  promise that nothing leaves their network.
- Use telephone words (patch, line, connect) lightly. One per section is enough. Do not use them for buttons, settings or
  errors.
- Avoid slogans in threes, exclamation marks, superlatives and comparisons with other apps.

## Not ours

- Do not use OpenClient's slogans or variations of them, such as "Your AI, Your Way", "Your AI. Your server. Your rules.",
  "Your server. Your models. Your control." and "Built in the open. Yours to explore." Writing for self-hosters makes
  these easy to repeat by accident, so describe the stack and skip claims about ownership or control.
- Do not start from an OpenClient sentence and change a few words. Write from the behavior, the code or a specification.
- Keep the credit to OpenClient and Arturo Carretero Calvo, the copyright notices and the license links. The credit is a
  fact about the project and is not marketing.
- Historical `CHANGELOG.md` entries stay as they are.
