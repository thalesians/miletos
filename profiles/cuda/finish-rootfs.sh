#!/bin/bash
# ΜΙΛΗΤΟΣ cuda edition: after every edition's setup has run (llama.cpp is built),
# remove the CUDA compiler again unless it is wanted on the device: kept with
# the research edition (for your own CUDA code) or with CUDA_KEEP_TOOLKIT=1.
# The CUDA runtime libraries the model server needs always stay.
set -euo pipefail
PROF=/miletos-profile
# shellcheck source=/dev/null
. "$PROF/versions"
v=${CUDA_VERSION//./-}
case ",${MILETOS_PROFILES:-}," in
  *,research,*) keep=1 ;;
  *) keep=${CUDA_KEEP_TOOLKIT:-0} ;;
esac
if [ "$keep" = 1 ]; then
  echo "cuda: keeping the CUDA compiler (nvcc) on the image"
else
  echo "cuda: removing the CUDA compiler (runtime libraries stay)"
  DEBIAN_FRONTEND=noninteractive apt-get purge -y -q "cuda-nvcc-$v" "cuda-cudart-dev-$v" \
    "libcublas-dev-$v" "cuda-nvml-dev-$v" >/dev/null
  DEBIAN_FRONTEND=noninteractive apt-get autoremove -y -q >/dev/null
  ldconfig
fi
apt-get clean
