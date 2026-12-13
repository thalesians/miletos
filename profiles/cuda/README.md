# ΜΙΛΗΤΟΣ cuda edition

NVIDIA GPUs with CUDA:  PROFILE=ai,cuda ./prep.sh -t pc
(also research,cuda for GPU PyTorch/TensorFlow, or research,ai,cuda)

- Kernel modules: NVIDIA's open-source modules (open-gpu-kernel-modules,
  version in `versions`), built against this kernel and signed with your
  module key (ML-DSA by default), like every other module.
- User-space driver: NVIDIA's installer of exactly the same version, with its
  kernel-module part switched off. Proprietary, under NVIDIA's licence.
- CUDA: compiler and libraries from NVIDIA's Debian 13 repository (version
  in `versions`). The compiler is removed again after building unless the
  research edition is included or CUDA_KEEP_TOOLKIT=1.
- With ai: llama.cpp gains a CUDA backend; the model server uses the CUDA
  devices automatically.
- With research: GPU builds of PyTorch and TensorFlow (separate lock file).
- miletos-cuda-check shows GPUs, driver, module signatures and CUDA libraries.

Requirements and limits:
- x86_64 PCs; NVIDIA GPUs from Turing (RTX 20 / T4) onwards (the open kernel
  modules and CUDA 13 don't support older cards).
- Not with FREE_ONLY=1 (proprietary), not for the PinePhone, and not for WSL
  (WSL gets CUDA from the Windows NVIDIA driver).
- With the trading edition (real-time kernel) it builds, but NVIDIA doesn't
  support PREEMPT_RT; test carefully.
- nouveau is blacklisted: NVIDIA's driver owns NVIDIA GPUs.

Files: versions (pinned NVIDIA and CUDA versions, GPU generations),
nvidia.lock (installer SHA-256), setup-rootfs.sh, finish-rootfs.sh,
priority (runs before the other editions), overlay/.
