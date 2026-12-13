#!/bin/bash
# ΜΙΛΗΤΟΣ cuda edition: NVIDIA user-space driver + CUDA compiler and libraries.
# Runs inside the image's root filesystem (chroot) while prep.sh builds it,
# before the other editions' setup (priority 10), with this folder mounted at
# /miletos-profile. The kernel modules are built and signed separately by
# prep.sh, against this kernel.
set -euo pipefail
PROF=/miletos-profile
# shellcheck source=/dev/null
. "$PROF/versions"
[ "$DEB_ARCH" = amd64 ] || { echo "cuda: only x86_64 (amd64) is supported" >&2; exit 1; }
cache=/root/.cache/pip/nvidia          # the persistent download cache
mkdir -p "$cache"

# ---- 1. NVIDIA user-space driver (same version as the kernel modules)
run="NVIDIA-Linux-x86_64-$NVIDIA_VERSION.run"
if [ ! -f "$cache/$run" ]; then
  echo "cuda: downloading $run"
  curl -fL --retry 3 -o "$cache/$run.part" \
    "https://download.nvidia.com/XFree86/Linux-x86_64/$NVIDIA_VERSION/$run"
  mv "$cache/$run.part" "$cache/$run"
fi
sum=$(sha256sum "$cache/$run" | cut -d' ' -f1)
known=$(awk -v f="$run" '$2==f {print $1}' "$PROF/nvidia.lock" | head -1)
if [ -n "$known" ] && [ "$known" != "$sum" ]; then
  echo "cuda: SHA-256 mismatch for $run (lock $known, file $sum)" >&2; exit 1
fi
if [ -z "$known" ]; then echo "$sum  $run" >> "$PROF/nvidia.lock"; echo "cuda: recorded SHA-256 of $run"; fi

# The installer's option for skipping kernel modules changed name over time.
nokm=--no-kernel-modules
sh "$cache/$run" --advanced-options 2>/dev/null | grep -q -- '--no-kernel-modules' || nokm=--no-kernel-module
echo "cuda: installing the NVIDIA $NVIDIA_VERSION user-space driver (no kernel modules)"
sh "$cache/$run" --silent --accept-license "$nokm" --no-x-check --no-nouveau-check \
   --no-install-compat32-libs --no-check-for-alternate-installs --no-distro-scripts \
   --tmpdir=/tmp
command -v nvidia-smi >/dev/null || { echo "cuda: nvidia-smi missing after install" >&2; exit 1; }

# ---- 2. CUDA compiler and libraries from NVIDIA's Debian 13 repository
echo "cuda: installing CUDA $CUDA_VERSION"
kr=$cache/cuda-keyring_1.1-1_all.deb
[ -f "$kr" ] || curl -fL --retry 3 -o "$kr" \
  "https://developer.download.nvidia.com/compute/cuda/repos/debian13/x86_64/cuda-keyring_1.1-1_all.deb"
dpkg -i "$kr" >/dev/null
apt-get update -q
v=${CUDA_VERSION//./-}
DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends \
  "cuda-nvcc-$v" "cuda-cudart-dev-$v" "libcublas-dev-$v" "cuda-nvml-dev-$v"
CUDA_HOME=/usr/local/cuda-$CUDA_VERSION
[ -x "$CUDA_HOME/bin/nvcc" ] || { echo "cuda: nvcc not found in $CUDA_HOME" >&2; exit 1; }
echo "$CUDA_HOME/targets/x86_64-linux/lib" > /etc/ld.so.conf.d/miletos-cuda.conf
ldconfig

# Settings for the other editions (ai builds llama.cpp's CUDA backend with them).
mkdir -p /etc/miletos
cat > /etc/miletos/cuda.env <<EOT
NVIDIA_VERSION=$NVIDIA_VERSION
CUDA_VERSION=$CUDA_VERSION
CUDA_HOME=$CUDA_HOME
CUDA_ARCHS="$CUDA_ARCHS"
EOT
cat > /etc/profile.d/miletos-cuda.sh <<EOT
# ΜΙΛΗΤΟΣ cuda edition
case ":\$PATH:" in *:$CUDA_HOME/bin:*) ;; *) PATH="\$PATH:$CUDA_HOME/bin" ;; esac
export PATH CUDA_HOME=$CUDA_HOME
EOT
echo "cuda: done (driver $NVIDIA_VERSION, CUDA $CUDA_VERSION)"
