# ΜΙΛΗΤΟΣ (miletos)

A small, secure, Debian-based Linux for **Intel/AMD PCs** and **WSL**, with a
**research** edition (compilers, LaTeX, Python ML, Jupyter), an **ai** edition
(local models with sandboxed coding agents), a **cuda** edition (NVIDIA driver
and CUDA) and a low-latency **trading** edition. It also builds for the
**PinePhone** (arm64). Everything is built from pinned sources by one script,
`prep.sh`.

- **Display name:** ΜΙΛΗΤΟΣ (Greek capitals: Miletus, home of Thales).
- **Technical name:** `miletos` (hostname, file names, WSL, kernel version).

What you get:

- A Debian 13 (trixie) userland with `apt`, systemd and DHCP networking.
- Your own kernel (Linux 7.3 stable), with modules signed with **ML-DSA**
  (post-quantum).
- Direct UEFI boot on PCs (no bootloader); U-Boot and TF-A on the PinePhone.
- Whole-disk images, a WSL package, and a manifest of every version that went in.
- Your own code compiled by Debian's own compiler and baked into the image.

---

## Contents

1. [Requirements](#requirements)
2. [Quick start](#quick-start)
3. [Targets and outputs](#targets-and-outputs)
4. [Build steps](#build-steps)
5. [Settings (environment variables)](#settings-environment-variables)
6. [Adding your own code and files](#adding-your-own-code-and-files)
7. [Writing images and installing](#writing-images-and-installing)
8. [Running in WSL](#running-in-wsl)
9. [Editions](#editions)
10. [The research edition](#the-research-edition)
11. [The ai edition (local AI and sandboxed agents)](#the-ai-edition-local-ai-and-sandboxed-agents)
12. [The cuda edition (NVIDIA GPUs)](#the-cuda-edition-nvidia-gpus)
13. [The trading edition (low latency)](#the-trading-edition-low-latency)
14. [Security](#security)
15. [Releasing](#releasing)
16. [Project layout](#project-layout)
17. [Troubleshooting](#troubleshooting)

---

## Requirements

- An **x86_64** Linux build host. WSL2 with Ubuntu on Windows works well.
- Roughly **40 GB** of free disk space and a good internet connection. The first
  build downloads the kernel, U-Boot, TF-A and Debian.
- `sudo` rights. The script creates Debian trees and disk images.

**Under WSL, the project must live in WSL's own filesystem** (for example
`~/miletos`), not under `/mnt/c`. The Windows drive breaks the build (Windows
line endings, and case-insensitive file names that corrupt the kernel source)
and is several times slower. The script refuses to run from `/mnt/...`.

Deactivate conda before building (`conda deactivate` until `(base)` disappears).
Its Python lacks modules the U-Boot build needs. The script checks for this.

## Quick start

```sh
cd ~/miletos
chmod +x prep.sh
./prep.sh deps                 # install host packages (once)

./prep.sh -t pc                # PC image:    out/miletos-pc.img
./prep.sh -t pc run            # boot it in QEMU (quit: Ctrl-A then X)
./prep.sh -t pc wsl            # WSL package: out/miletos.wsl
```

For the PinePhone, use `-t pinephone` instead (see
[Targets and outputs](#targets-and-outputs)).

Log in as `root` with password `miletos`; you'll be asked to choose a new one.

A full first build takes a while: Debian trees, the tool root and a full kernel.
Later builds reuse almost everything.

## Targets and outputs

| Target | Select with | Boots via | Output |
|---|---|---|---|
| Intel/AMD PC, UEFI | `-t pc` | kernel as `\EFI\BOOT\BOOTX64.EFI` | `out/miletos-pc.img` |
| WSL (Windows) | `-t pc wsl` | Microsoft's WSL kernel | `out/miletos.wsl` |
| PinePhone (Allwinner A64, arm64) | `-t pinephone` | U-Boot → kernel | `out/miletos-pinephone.img` |

Always give `-t`: without it, the script currently builds for the PinePhone.

With editions (see below), names gain suffixes: `out/miletos-pc-research.img`,
`out/miletos-pc-research-trading.img`, `out/miletos-research.wsl`.

Alongside each image:

- `out/miletos-<variant>.manifest` records the kernel, U-Boot and TF-A commits,
  the kernel version, module signing, profile, boot arguments, and every Debian
  package with its version.
- `out/miletos-<variant>-sources.tar` (from `./prep.sh sources`) holds the
  corresponding source for GPL compliance.

**Disk layout:**

- **PC (GPT):** an EFI system partition, then the ext4 root (`ΜΙΛΗΤΟΣ`).
- **PinePhone (MBR):** U-Boot at 8 KiB, then a FAT boot partition
  (`MILETOSBOOT`: `Image`, device tree, `extlinux/extlinux.conf`), then the
  ext4 root.

The root partition is found by a fixed PARTUUID, so no initramfs is needed.

## Build steps

`./prep.sh -t pc|pinephone [step ...]`. With no step, `all` runs.

| Step | What it does |
|---|---|
| `deps` | Install host packages (apt). `all` runs it automatically if anything is missing. |
| `fetch` | Clone, or move to, the pinned Linux, U-Boot and TF-A versions. |
| `atf`, `uboot` | Build TF-A and U-Boot (PinePhone only). |
| `kernel` | Configure and build the kernel and signed modules inside the Debian tool root. |
| `rootfs` | Build the Debian root filesystem (mmdebstrap) and configure it. |
| `sysroot` | Build the build root used to compile your code (`apps` builds it when needed). |
| `apps` | Build each `src/<name>/` project and install it into the image. |
| `overlay` | Copy overlay files into the image and enable systemd units. |
| `image` | Assemble the disk image and write the manifest. |
| `all` | `deps` if needed, then `fetch`, `atf`, `uboot`, `kernel`, `rootfs`, `apps`, `overlay`, `image`. |
| `run` | Boot the PC image in QEMU with UEFI firmware (PC only). |
| `flash /dev/sdX` | Write the image to a disk or SD card (**erases it**; asks you to confirm). |
| `sources` | Bundle the corresponding source for the image. |
| `wsl` | Package the PC root filesystem as a `.wsl` file. |
| `clean` | Remove `build/` and `out/`. Sources and `keys/` are kept. |

Common partial rebuilds:

```sh
./prep.sh -t pc apps overlay image           # after changing your code or overlay
./prep.sh -t pc kernel image                 # after changing kernel settings
./prep.sh -t pc rootfs apps overlay image    # after changing packages.txt
```

## Settings (environment variables)

Put them before the command, e.g. `MODSIGN=mldsa87 ./prep.sh -t pc`.

| Variable | Default | Meaning |
|---|---|---|
| `TARGET` | `pinephone` | Same as `-t`: `pc` or `pinephone`. |
| `PROFILE` | `standard` | Edition(s) from `profiles/`, comma-separated: `research`, `trading`, `research,trading`. |
| `ISOLATE_CPUS` | (none) | Trading: isolate these CPUs at boot, e.g. `2-7`. |
| `PIP_UPDATE` | `0` | Research/ai: `1` re-resolves the Python packages and rewrites the lock files. |
| `CUDA_KEEP_TOOLKIT` | `0` | Cuda: `1` keeps the CUDA compiler on the image (kept anyway with research). |
| `AI_MODELS` | (none) | Ai: bake these models into the image, e.g. `gpt-oss-20b` (names from `profiles/ai/models.txt`). |
| `DTB_REV` | `1.2` | PinePhone board revision: `1.0`, `1.1` or `1.2`. |
| `SUITE` | `trixie` | Debian release. |
| `MIRROR` | `http://deb.debian.org/debian` | Debian mirror. |
| `DEBIAN_SNAPSHOT` | (none) | Build from snapshot.debian.org at a time, e.g. `20261212T000000Z`, for reproducible builds. |
| `FREE_ONLY` | `0` | `1`: apt sources use `main` only (no `non-free-firmware`). |
| `LINUX_REF` | `linux-7.3.y` | Kernel branch or tag from the stable tree. |
| `MODSIGN` | `mldsa65` | Module signing: `mldsa44`, `mldsa65`, `mldsa87`, `ecdsa` or `off`. |
| `UBOOT_REF` | `v2026.10` | U-Boot release tag. |
| `ATF_REF` | `lts-v2.14` | TF-A long-term-support branch. |
| `ROOT_PASSWORD` | `miletos` | Root password baked into the image. |
| `FORCE_PASSWORD_CHANGE` | `1` | Root must choose a new password at first login (`0` to skip). |
| `ROOT_MB` | `2048` | Minimum root partition size in MiB. |
| `JOBS` | `nproc` | Parallel build jobs. |

About the kernel: 7.3 is expected to be the 2026 long-term-support kernel but
hasn't been confirmed. `LINUX_REF=linux-6.18.y MODSIGN=ecdsa` switches to the
confirmed LTS, which predates ML-DSA module signing.

## Adding your own code and files

Everything here is optional and lives next to `prep.sh`.

```
src/<name>/Makefile   your programs
overlay/              files copied onto / of the image
overlay.pc/           ...only for the PC image (likewise overlay.pinephone/)
enable.txt            systemd units to enable, one per line
packages.txt          extra Debian packages for the image
dev-packages.txt      build-only packages (e.g. libfoo-dev), not in the image
```

**Programs (`src/`).** Each folder needs a Makefile with `all` and `install`
targets that respects `DESTDIR` and `PREFIX`. The script copies the project
into a Debian build root of the target and runs `make`, then
`make install DESTDIR=… PREFIX=/usr/local` there. Only the installed files go
into the image.

- **Debian's own compiler:** your code is built by Debian's gcc, so it links
  against exactly the libraries the device runs. On the PinePhone target,
  arm64 is emulated, which is slower but exact.
- **Libraries:** put the `-dev` package in `dev-packages.txt` and its runtime
  library in `packages.txt`.

**Example app.** `src/hello` shows Thales of Miletus (37 columns wide, so it
fits small screens) on the console at boot, then logs uptime every minute. It's
started by `overlay/etc/systemd/system/hello.service`, which is enabled in
`enable.txt`. On the device, `journalctl -u hello` shows its output.

## Writing images and installing

**PC:** write the image to a USB stick or disk and boot it in UEFI mode. Turn
Secure Boot off; the images aren't signed for it yet. Wired networking works
out of the box via DHCP.

**Writing the image from WSL:** `./prep.sh -t pc flash /dev/sdX`. WSL can't
see USB drives unless you attach them with `usbipd`.

**Easier on Windows:** copy `out/miletos-*.img` to Windows and write it with
balenaEtcher or Rufus.

**PinePhone:** write `out/miletos-pinephone.img` to an SD card the same way,
insert it and power on. The PinePhone boots from SD before eMMC, so your
installed system is left alone. A serial console is available through the
headphone jack with a PinePhone serial cable at 115200 baud (hardware kill
switch 6 selects UART).

## Running in WSL

```sh
./prep.sh -t pc all wsl
cp out/miletos.wsl /mnt/c/Users/<you>/Downloads/
```

In Windows, double-click `miletos.wsl` (or run `wsl --install --from-file
miletos.wsl`), then `wsl -d miletos`.

- **Kernel:** WSL always uses Microsoft's kernel, so your kernel and modules
  aren't included.
- **systemd:** it's on, so services such as `hello` run.
- **Networking and DNS:** provided by WSL.
- **Reinstalling:** to install a new version, first run
  `wsl --unregister miletos`. This **deletes everything inside it**.

## Editions

Editions live in `profiles/<name>/` and are selected with `PROFILE`. They can be
combined, e.g. `PROFILE=research,trading`.

| Edition | Adds | Kernel |
|---|---|---|
| `standard` (default) | the base system | standard |
| `research` | gcc/g++/gfortran, LaTeX + BibTeX, Python with NumPy, pandas, SciPy, scikit-learn, PyTorch, TensorFlow, Keras, Jupyter | standard (reuses the standard build) |
| `ai` | llama.cpp model server (CPU + Vulkan GPUs), OpenCode and Aider in a sandbox, model management | standard |
| `cuda` | NVIDIA driver (open kernel modules, signed) and CUDA; GPU builds for ai and research | standard |
| `trading` | real-time kernel, CPU isolation, huge pages, PTP/chrony, latency tools | real-time |

Each edition gets its own build folder (`build/pc-research/`) and image name.
Editions that don't change the kernel share the kernel build, so `research`
doesn't trigger another kernel build.

An edition folder can contain:

| File | Purpose |
|---|---|
| `packages.txt` | Debian packages |
| `kernel-required.frag`, `kernel-optional.frag` | kernel options (also `.<target>.frag`) |
| `cmdline` | kernel boot arguments |
| `overlay/` | files copied onto the image |
| `enable.txt` | systemd units to enable |
| `packages-nonfree.txt` | Debian packages from `non-free-firmware` (skipped with `FREE_ONLY=1`) |
| `setup-rootfs.sh` | a script run inside the new root filesystem, with network access |
| `finish-rootfs.sh` | a script run after every edition's setup |
| `priority` | order of the setup scripts (lower runs first; default 50) |

## The research edition

```sh
PROFILE=research ./prep.sh -t pc                  # out/miletos-pc-research.img
PROFILE=research ./prep.sh -t pc wsl              # out/miletos-research.wsl
```

**From Debian:**

- `gcc`, `g++`, `gfortran`, `make`, `cmake`, `pkg-config`, `git`
- TeX Live with `pdflatex`, `bibtex`, `biber` and `latexmk`

**In `/opt/miletos/research`**, a Python virtual environment installed with pip
(Python 3.13, from Debian):

- NumPy, pandas, SciPy, scikit-learn, matplotlib
- PyTorch (CPU build), TensorFlow, Keras
- JupyterLab, Notebook, ipywidgets

It's first on everyone's `PATH` (`/etc/profile.d/miletos-research.sh`), so
`python`, `pip` and `jupyter` are ready after login. Scripts that start with
`#!/usr/bin/python3` keep using Debian's own Python.

**Why pip for the Python stack?** Debian doesn't package TensorFlow, and its
PyTorch is older. Installing the whole Python stack in one environment avoids
mixing Debian and pip versions of NumPy.

**Pinned versions.**

- The first build resolves the newest compatible versions and records them in
  `profiles/research/requirements.lock.<arch>` (`amd64`, `arm64`).
- Later builds install exactly those versions, from a local download cache
  (`build/pip-cache-<arch>`).
- Keep the lock files with the project, because they're what make builds
  repeatable.
- To move to newer versions: `PIP_UPDATE=1 PROFILE=research ./prep.sh -t pc`.
- To add a package, list it in `profiles/research/requirements.txt` and
  re-resolve with `PIP_UPDATE=1`.

**Using it:**

```sh
miletos-research-check        # versions + small NumPy / PyTorch / Keras tests
jupyter lab --no-browser      # then open the printed http://localhost:8888/... link
```

In WSL, the Jupyter link opens in your Windows browser. A kernel called
"Python (ΜΙΛΗΤΟΣ research)" is also registered for any other Jupyter
installation.

**Installing more packages on a running system:** use
`sudo /opt/miletos/research/bin/pip install <package>`, or your own
environment (`python -m venv ~/venv`). Packages installed by hand aren't
recorded in the lock file. Add them to `requirements.txt` to make them part of
the image.

**Notes:**

- **Size:** the research edition adds a few GB (TeX Live, PyTorch,
  TensorFlow); the root partition is sized automatically.
- **PinePhone:** it builds for the PinePhone too, but installing under arm64
  emulation is slow, and the phone has little memory for TensorFlow.
- **No GPU:** PyTorch is the CPU build, and TensorFlow has no CUDA libraries.

## The ai edition (local AI and sandboxed agents)

```sh
PROFILE=ai ./prep.sh -t pc                          # out/miletos-pc-ai.img
PROFILE=ai AI_MODELS=gpt-oss-20b ./prep.sh -t pc    # with the model baked in
PROFILE=research,ai ./prep.sh -t pc wsl             # research + AI in WSL
```

There are three parts: a **model server**, two **coding agents**, and a
**sandbox** that keeps the agents away from everything except the folder you
give them.

**Model server (`miletos-llm.service`).**

- **Engine:** llama.cpp, built from a pinned release, serving an
  OpenAI-compatible API on `127.0.0.1:8080` only.
- **CPU:** the build includes optimised backends for every x86-64 generation
  and picks the right one at run time, so one image runs well on any PC.
- **GPU:** through Vulkan, for AMD and Intel (Mesa) and NVIDIA (the open NVK
  driver; RTX 20-series and newer). The PC kernel now includes the AMD, NVIDIA
  (nouveau) and Intel GPU drivers, and the edition installs GPU firmware unless
  `FREE_ONLY=1`.
- **Confinement:** it runs as a throwaway user. It can read the models and use
  the GPU, its network is limited to loopback so it never fetches anything,
  and it has no privileges.
- **Settings:** `/etc/miletos/llm.conf` (model, context size, GPU layers,
  threads). Apply changes with `sudo systemctl restart miletos-llm`.

**Models.**

```sh
miletos-model list                       # catalogue, installed models, current model
sudo miletos-model pull gpt-oss-20b      # download (about 13 GB) and verify
sudo miletos-model use gpt-oss-20b       # switch the server to it
sudo miletos-model pull https://huggingface.co/<repo>/resolve/main/<file>.gguf
```

- **Default model:** `gpt-oss-20b`. It's a mixture-of-experts model (only a
  few billion parameters active per token), so it's usable on a CPU and fits a
  16 GB GPU.
- **Adding models:** add lines to `profiles/ai/models.txt`. Any GGUF file works.
- **Hashes:** every model's SHA-256 is recorded the first time it's
  downloaded, in `profiles/ai/models.lock` at build time and
  `/etc/miletos/models.lock` on the device. It's checked on every later
  download. A file that doesn't match is discarded.
- **Baking:** use `AI_MODELS=…` for machines without internet access (such as
  trading servers). Baked models make the image correspondingly larger.

**Agents.**

```sh
cd ~/project
sudo miletos-agent                # OpenCode in the current folder
sudo miletos-agent aider ~/repo   # Aider in ~/repo
sudo miletos-agent opencode . -- run "add tests for parser.py"
```

- **Pinned versions:** OpenCode is pinned and checked against the hash npm
  publishes. Aider is pinned and runs in its own Python 3.12, because its
  current release doesn't support Python 3.13; its dependencies are locked in
  `profiles/ai/aider.lock.<arch>`.
- **No setup:** both are pre-configured for the local model.
- **Tested offline:** I ran both against a local model server with all
  networking cut except loopback, and both worked.

**The sandbox.** `miletos-agent` runs the agent **as you**, inside a systemd
sandbox:

- **Files:** only the project folder is writable. The rest of your home is
  hidden (your `~/.gitconfig` is visible read-only), and the system is
  read-only.
- **Network:** loopback only. It can reach the model server, nothing else.
- **Privileges:** none. No root, no new privileges, no devices, and kernel
  settings are protected.
- **Transcripts:** every session is recorded in
  `~/.local/share/miletos-agent/transcripts/`. Agent settings also live there.
- **Guard rails:** it refuses to run on `/`, your home folder or system
  folders, and on folders you don't own.

**Checking:** `miletos-ai-check` shows versions, GPUs and compute devices, and
asks the model one question, reporting its speed.

**Combining editions:**

- **research:** with `PROFILE=research,ai`, agents can run the research
  Python environment inside the project.
- **trading:** with `PROFILE=ai,trading`, the model server stays on the
  housekeeping CPUs and never touches the isolated trading cores.

**Notes:**

- **Build time:** the image build compiles llama.cpp; the multi-CPU and Vulkan
  backends take a while. For the PinePhone it's CPU-only and slow to build
  under emulation. The phone can only run very small models, so treat it as a
  client of a bigger machine.
- **NVIDIA:** on its own, the ai edition uses NVIDIA cards through Vulkan
  (open NVK driver). Add the **cuda** edition (`PROFILE=ai,cuda`) for CUDA,
  which is faster.

## The cuda edition (NVIDIA GPUs)

```sh
PROFILE=ai,cuda ./prep.sh -t pc                 # local AI on NVIDIA GPUs with CUDA
PROFILE=research,ai,cuda ./prep.sh -t pc        # + GPU PyTorch/TensorFlow, nvcc kept
miletos-cuda-check                              # on the device
```

**What it adds:**

| Part | Source | Licence |
|---|---|---|
| Kernel modules (`nvidia`, `nvidia-uvm`, `nvidia-drm`, ...) | NVIDIA's open-source modules, built for this kernel and **signed with your module key**, like every other module | MIT/GPL |
| User-space driver (`libcuda`, `nvidia-smi`, ...) | NVIDIA's installer of the **same version**, kernel part switched off | NVIDIA proprietary |
| CUDA compiler and libraries | NVIDIA's Debian 13 repository | NVIDIA proprietary |

**Versions.** The versions are pinned in `profiles/cuda/versions`: driver
620.85.02 (the R620 production branch) and CUDA 13.5. The driver installer's
SHA-256 is recorded in `profiles/cuda/nvidia.lock` on first download and
checked afterwards. Kernel modules and user-space driver must always be the
same version, so change both together by editing `NVIDIA_VERSION`.

**Effect on the other editions:**

- **ai:** llama.cpp gains a CUDA backend, compiled for every GPU generation
  from Turing to Blackwell (`CUDA_ARCHS` in `versions`). The model server
  picks the CUDA devices automatically, so a card isn't counted twice
  alongside Vulkan.
- **research:** PyTorch and TensorFlow come in their GPU builds, locked in
  `requirements.lock.amd64-cuda`, and `nvcc` stays on the image for your own
  CUDA code.
- **Without research:** the CUDA compiler is removed after the build (only
  runtime libraries stay), unless you set `CUDA_KEEP_TOOLKIT=1`.

**On the device:**

- `nouveau` is blacklisted; NVIDIA's driver takes the card.
- A boot service creates the NVIDIA device files, so the sandboxed model
  server can use the GPU without privileged helpers.
- `miletos-cuda-check` shows the GPUs, driver, module version and signer, the
  CUDA libraries, and the devices llama.cpp sees.

**Limits:**

- **Hardware:** x86_64 only, with NVIDIA GPUs from Turing (RTX 20-series, T4)
  onwards. NVIDIA's open modules and CUDA 13 don't support older cards.
- **Not allowed with `FREE_ONLY=1`** (the driver is proprietary), and not on
  the PinePhone.
- **No WSL package:** WSL gets CUDA from the Windows NVIDIA driver, and a Linux
  driver inside WSL would break it. Use a non-cuda edition for WSL.
- **With trading:** it builds on the real-time kernel, but NVIDIA doesn't
  support PREEMPT_RT, so test it before relying on it.
- **Distributing images:** they contain NVIDIA's proprietary software under
  NVIDIA's licences. The source bundle covers the open kernel modules only.

## The trading edition (low latency)

```sh
PROFILE=trading ./prep.sh -t pc                     # out/miletos-pc-trading.img
PROFILE=trading ISOLATE_CPUS=2-7 ./prep.sh -t pc    # also isolate CPUs 2-7 at boot
```

The trading edition builds in its own folders (`build/pc-trading/`), so it
doesn't disturb the standard build. Combine it with research as
`PROFILE=research,trading`.

**Kernel:**

- real-time (`PREEMPT_RT`), with a 1000 Hz timer;
- explicit huge pages (`HUGETLBFS`). The real-time kernel has no transparent
  huge pages, because their background compaction causes latency spikes, so
  allocate huge pages explicitly (`mmap` with `MAP_HUGETLB`, or
  `/dev/hugepages`);
- tickless operation on isolated CPUs (`NO_HZ_FULL`);
- huge pages, PTP and PPS support;
- boot arguments `skew_tick=1 nowatchdog`;
- PC builds also get drivers for network cards with hardware timestamps
  (Intel igb/igc/ixgbe/ice, Mellanox mlx5, Solarflare sfc).

**CPU isolation.** There are two layers:

- **At boot, with `ISOLATE_CPUS`:** adds `isolcpus=domain,managed_irq,…`,
  `nohz_full=…` and `rcu_nocbs=…` for those CPUs. This is machine-specific:
  check the CPU layout with `lstopo` and leave at least one full core for
  housekeeping. On PCs these arguments are built into the kernel, so changing
  them means a rebuild. On the PinePhone they're in
  `extlinux/extlinux.conf` on the boot partition.
- **At runtime, always:** `miletos-lowlatency.service` keeps system services,
  logins and interrupts on the housekeeping CPUs and gives the rest to
  `trading.slice`. By default it reserves everything except CPU 0 and its
  hyperthread sibling, or uses the boot-isolated CPUs if there are any. On
  machines with fewer than 4 CPUs, nothing is reserved.

**Tuning applied at every boot** (settings in `/etc/miletos/lowlatency.conf`;
apply changes with `systemctl restart miletos-lowlatency`):

| Setting | Default |
|---|---|
| `ISOLATED_CPUS` | `auto` |
| `HUGEPAGES_2M` | `512` (1 GiB) |
| `CPU_GOVERNOR` | `performance` |
| `THP` (transparent huge pages) | `madvise`; ignored on the real-time kernel, which has none |
| `DMA_LATENCY_US` | `0`: CPUs stay out of deep idle states (held by `miletos-cpu-dma-latency.service`) |

The service also moves interrupts and kernel work queues to the housekeeping
CPUs, and switches off timer migration and NUMA balancing.

**Clock synchronisation:**

- **chrony** uses NIC hardware timestamps wherever the card supports them
  (`/etc/chrony/conf.d/miletos.conf`).
- **linuxptp** is installed for PTP networks. Run `ptp4l` on the PTP
  interface, then point chrony at the NIC clock with the `refclock PHC` line
  in that file.

**Tools:**

```sh
sudo miletos-isolated -p 80 -- ./strategy   # run on the isolated CPUs, SCHED_FIFO 80, as you
sudo miletos-isolated -c 4 -- ./feed        # pin to CPU 4
miletos-latency-check                       # show the tuning
sudo miletos-latency-check 300              # ...and measure latency for 5 minutes (cyclictest)
```

`miletos-isolated` runs the program in `trading.slice`, as the user who ran
`sudo`, with memory locking allowed and attached to your terminal.

Also installed: `cyclictest` (rt-tests), `numactl`, `lstopo` (hwloc), `ethtool`
and `pps-tools`.

Measure on the real trading hardware. QEMU boots the image, but its latency
figures are meaningless. Under WSL, the tuning services skip themselves.

## Security

**Post-quantum.**

- **Encrypted connections:** Debian trixie already uses hybrid post-quantum key
  exchange by default, in OpenSSH (`mlkem768x25519-sha256`) and OpenSSL 3.5
  TLS (`X25519MLKEM768`).
- **Kernel modules:** signed with ML-DSA-65 by default; unsigned modules are
  refused.

**Module signing key.**

- **Where it lives:** created on the first kernel build in
  `keys/modsign-<target>-<algorithm>.pem` and reused afterwards, so you can sign
  out-of-tree drivers with it too.
- **What to do:** **back up `keys/`, and never share or ship it.** Anyone with
  the key can load code into your kernel. The image and the sources bundle
  never contain it.

**Tool root.** The kernel is built inside a Debian tool root
(`build/toolroot`), which provides the same gcc and OpenSSL 3.5 on any host.
That OpenSSL is what makes ML-DSA signing possible. While it builds, your
project folder is temporarily mounted inside the tool root. Every deletion in
the script unmounts first and refuses to proceed if anything is still mounted.

**Pinned and reproducible.**

- **Pinned versions:** Linux, U-Boot and TF-A are pinned (see the settings
  table).
- **Reproducible builds:** with `DEBIAN_SNAPSHOT`, the Debian part can be
  rebuilt exactly as it was.
- **What went in:** the manifest records exactly what went into each image.

**GPL and licensing.**

- **Free software:** everything in the image is free software. `FREE_ONLY=1`
  also removes `non-free-firmware` from apt's sources.
- **When you distribute images:** ship `./prep.sh sources` with them.
- **Naming:** describe ΜΙΛΗΤΟΣ as "based on Debian", not as "Debian".

**Not yet done:** UEFI Secure Boot signing and signed images. Post-quantum
Secure Boot is still emerging in PC firmware.

## Releasing

`release.sh` packages whatever is in `out/` for a GitHub release:

```sh
./release.sh v2026.12.0              # prepare release/v2026.12.0/ and check it
./release.sh v2026.12.0 --publish    # create the GitHub release (needs gh)
```

It does the following:

- **Compresses** each image with xz. balenaEtcher, Rufus and Raspberry Pi
  Imager read `.img.xz` directly.
- **Adds** the `.wsl` packages, manifests and source bundles.
- **Refuses cuda images**, which contain NVIDIA's proprietary software.
- **Splits** files over GitHub's 2 GiB limit into `.part00`, `.part01`, ...
  and records checksums of both the parts and the joined file.
- **Signs** `SHA256SUMS` with **ML-DSA-65** (post-quantum) and **Ed25519**.
- **Writes** `NOTES.md` with install and verification instructions, used as
  the release text.

**Release signing keys:**

- **Private keys:** created on first use in `keys/`. Back them up, and never
  commit or share them.
- **Public keys:** go to `release-keys/`. Commit them, so users can check
  releases against keys published in the repository.
- **Where ML-DSA signing runs:** it needs OpenSSL 3.5. If your host's OpenSSL
  is older, the script uses the Debian tool root's.

## Project layout

```
prep.sh                  the build script (./prep.sh -h for a summary)
README.md                this file
profiles/cuda/           the cuda edition: pinned NVIDIA/CUDA versions, installer
                         hash, setup and finish scripts, device service
profiles/ai/             the ai edition: pinned versions, model catalogue and
                         hashes, setup script, service, agent sandbox tools
profiles/research/       the research edition: Debian packages, Python
                         requirements and lock files, setup script, tools
profiles/trading/        the low-latency edition: kernel options, boot args,
                         packages, services, scripts (see its README.md)
src/hello/               example app (Thales at boot)
overlay/                 files copied onto the image (/etc/issue, hello.service)
enable.txt               units enabled at boot
packages.txt             extra packages for the image
dev-packages.txt         build-only packages
wsl/miletos.ico          icon for the WSL package
release.sh               packages out/ for a GitHub release (see Releasing)
keys/                    module and release signing keys (private! never commit)
release-keys/            release signing public keys (commit these)

linux/ u-boot/ arm-trusted-firmware/ nvidia-open/
                         pinned sources (created by fetch)
build/                   all build trees (safe to delete with ./prep.sh clean)
out/                     images, manifests, WSL packages, source bundles
```

## Troubleshooting

| Symptom | Fix |
|---|---|
| `Run this from WSL's own filesystem` | Move the project out of `/mnt/c`: `mv /mnt/c/.../miletos ~/`. |
| `invalid syntax in conditional` (make) | Windows line endings: re-clone inside WSL (`./prep.sh clean`, delete the source folders, build again). |
| `A conda env is active` | `conda deactivate` until `(base)` is gone; or `conda config --set auto_activate_base false`. |
| `swig` / `pyelftools` missing | `./prep.sh deps`. |
| `qemu binfmt not registered` (PinePhone builds) | In WSL, add `[boot]` / `systemd=true` to `/etc/wsl.conf`, run `wsl --shutdown` in Windows, reopen. |
| `kernel ... has no ML-DSA module signing` | Use a 7.0+ `LINUX_REF`, or `MODSIGN=ecdsa`. |
| WSL: `Failed to start the systemd user session` | Fixed in current images; on an old one: `apt install libpam-systemd dbus-user-session`, then `wsl --terminate miletos`. |
| Greek shows as boxes on the text console | `console-setup` sets a Greek font at boot; check `/etc/default/console-setup`. |
| `NVIDIA module ... is not signed` / module build errors | The pinned driver may not support this kernel yet: try a newer `NVIDIA_VERSION` in `profiles/cuda/versions`. |
| `nvidia-smi` fails on the device | `miletos-cuda-check`; is `nouveau` loaded? Is the GPU Turing or newer? |
| `miletos-llm` inactive, log says `no model` | `sudo miletos-model pull gpt-oss-20b`. |
| Agent says it can't reach the model | `systemctl status miletos-llm`; `miletos-ai-check`. |
| `edition 'research' setup failed` | Usually a network problem reaching PyPI or download.pytorch.org; run the build again (downloads are cached). |
| `refusing to delete ...: something is still mounted` | `findmnt | grep miletos/build` shows what; unmount it (`sudo umount -l <path>`) and retry. |
