---
title: On-device models
description: Chat offline with Apple Intelligence or a downloaded MLX model.
---

Jackfield can run a text model on your iPhone, iPad or Mac. Text chat then works offline and needs no server.

## Choose a model

Open **Models** and look under **On Device**.

| Model | What it needs |
| --- | --- |
| Apple Intelligence | A device that supports it, with Apple Intelligence turned on. The system manages the model, so there is nothing to download in Jackfield. |
| Qwen3 0.6B | The smallest download. |
| Qwen3 1.7B | A larger download and more memory. |
| Qwen3 4B | The largest download, and the most memory. |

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
