---
title: On-device models
description: Chat offline with Apple Intelligence or a downloaded MLX model.
---

Jackfield can run a text model on your iPhone, iPad or Mac. Text chat then works offline and needs no server.

## Choose a model

Open **Models** and look under **On Device**.

**Apple Intelligence** works on devices that support it, with Apple Intelligence turned on. The system manages the model, so there is nothing to download in Jackfield.

**Qwen3** works on devices without Apple Intelligence too, after one download. It is a family of open language models made by Alibaba's Qwen team. Jackfield downloads them from the team's own pages on [Hugging Face](https://huggingface.co/Qwen), a public site for sharing AI models. They use the Apache 2.0 license, and they are compressed to 4 bits so that they fit on a phone, tablet or laptop.

| Model | Download | Choose it for |
| --- | --- | --- |
| [Qwen3 0.6B](https://huggingface.co/Qwen/Qwen3-0.6B-MLX-4bit) | About 330 MB | Trying on-device chat, or a device with little free space. |
| [Qwen3 1.7B](https://huggingface.co/Qwen/Qwen3-1.7B-MLX-4bit) | About 930 MB | A middle choice. |
| [Qwen3 4B](https://huggingface.co/Qwen/Qwen3-4B-MLX-4bit) | About 2.2 GB | The most capable of the three. It also needs the most memory. |

The number in each name is the model's size in billions of parameters. Larger models usually answer better, but they are slower and use more memory.

The Qwen3 models run with [MLX](https://github.com/ml-explore/mlx-swift-lm). They need a physical device with Apple silicon, so they do not run in the iOS Simulator. The app checks your device and tells you if a model needs more memory or a newer GPU.

## Download a model

1. Select the model to open **Model Info**.
2. Choose **Check Download Size and License**. This is when the app first contacts Hugging Face.
3. Review the size and license, then choose **Confirm Download**.
4. When the model is ready, choose **Set as Default** to use it for new chats.

You can pause and resume a download. The app checks the files against the published hashes before it installs them. Downloaded models are left out of device backups and iCloud.

To free up space, choose **Remove Model**. Your chats are kept.

## Switch models

You can pick an on-device model from the model picker in any chat. If you switch an on-device chat to a server model, the app asks first, because earlier messages and attachments may then be sent to your server.

## Use tools

Models that support tools can use the date and time, and your saved memory, while offline.

Web search, image tools and MCP servers are off at first in on-device chats. To allow them for one chat, choose **Enable server tools** in that chat. The model still runs on your device, but details from the chat can go to your server and to the tools you use. The permission ends when you close the chat or change its model.

## Limits

- On-device models handle text only. Images need a server tool.
- Long chats are limited by the model and by the memory of your device. **Model Info** shows the context window.
- Only one downloaded model can answer at a time.
