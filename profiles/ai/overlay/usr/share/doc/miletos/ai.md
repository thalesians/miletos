# ΜΙΛΗΤΟΣ ai edition

Local AI with sandboxed coding agents:  PROFILE=ai ./prep.sh -t pc

- Model server: llama.cpp (pinned release, built from source) as
  miletos-llm.service, an OpenAI-compatible API on 127.0.0.1 only. It runs as a
  throwaway user with read-only models, GPU access and no network.
  - CPU: backends for every x86-64 generation, chosen at run time
  - GPU: Vulkan (AMD and Intel via Mesa, NVIDIA via the open NVK driver)
- Agents: OpenCode (pinned, hash-checked) and Aider (pinned, its own Python 3.12)
- miletos-agent: runs either agent as you, confined to one project folder,
  with loopback-only network and no privileges; transcripts are kept
- miletos-model: pull models (SHA-256 checked), switch, list, remove
- miletos-ai-check: versions, GPUs, and a test question to the model

Files here:
- versions                 pinned llama.cpp / OpenCode / Aider / uv
- packages.txt             Debian packages (build tools, Vulkan, Mesa)
- packages-nonfree.txt     GPU firmware (skipped with FREE_ONLY=1)
- models.txt, models.lock  model catalogue and recorded SHA-256 hashes
- aider.lock.<arch>        Aider's resolved dependencies (written on first build)
- setup-rootfs.sh          builds llama.cpp, installs OpenCode and Aider
- overlay/                 service, configuration, tools
