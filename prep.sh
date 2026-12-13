#!/usr/bin/env bash
# prep.sh - ΜΙΛΗΤΟΣ (miletos): build a small Debian-based Linux (with apt) for
#           Intel/AMD PCs (x86_64, UEFI) and WSL, or the PinePhone (arm64).
#
# Run from the miletos directory, inside WSL's own filesystem (not /mnt/c).
#
#   ./prep.sh -t pc                  # PC USB/disk image (UEFI)
#   ./prep.sh -t pc run              # boot the PC image in QEMU
#   ./prep.sh -t pc wsl              # out/miletos.wsl - double-click in Windows
#   PROFILE=trading ./prep.sh -t pc  # low-latency edition: out/miletos-pc-trading.img
#   PROFILE=research ./prep.sh -t pc # research stack (gcc, LaTeX, Python ML, Jupyter)
#   PROFILE=research,trading ...     # editions combine
#   PROFILE=ai ./prep.sh -t pc       # local AI: llama.cpp + OpenCode + Aider, sandboxed
#   PROFILE=ai,cuda ./prep.sh -t pc  # ...plus NVIDIA driver + CUDA (proprietary user space)
#   ./prep.sh -t pinephone           # PinePhone SD-card image (arm64)
#   ./prep.sh -t pc flash /dev/sdX   # write the image to a disk (DESTRUCTIVE)
#   ./prep.sh -t pc apps overlay image   # rebuild just your code + image
#
# Steps: deps fetch atf uboot kernel rootfs sysroot apps overlay image all
#        run flash sources wsl clean
#        (atf and uboot are PinePhone-only; run is PC-only)
#
# Your own stuff (all optional, next to this script):
#   src/<name>/Makefile   built with Debian's own compiler inside a build root
#                         of the target, then 'make install DESTDIR=.. PREFIX=/usr/local'
#   overlay/              copied onto / of the image (overlay.<target>/ too)
#   enable.txt            systemd units to enable, one per line
#   packages.txt          extra Debian packages for the image (and build root)
#   dev-packages.txt      build-only packages (e.g. libfoo-dev), build root only
#
# Output: out/miletos-<variant>.img - a whole-disk image, where <variant> is
#         the target, or target-profile (e.g. pc-trading). Write it with
#         './prep.sh flash /dev/sdX', or copy it to Windows and use
#         balenaEtcher / Rufus / Raspberry Pi Imager.
#         out/miletos-<variant>.manifest - exact versions that went in.
#         './prep.sh sources' -> out/miletos-<variant>-sources.tar for
#         GPL compliance when you give the image to anyone else.
#
# Environment overrides:
#   TARGET=pc|pinephone     same as -t (give it: the default is still pinephone)
#   DTB_REV=1.2             PinePhone board revision (1.0, 1.1, 1.2)
#   SUITE=trixie            Debian release for the root filesystem
#   MIRROR=http://deb.debian.org/debian
#   DEBIAN_SNAPSHOT=20261212T000000Z  build from snapshot.debian.org at that
#                           time (reproducible); the image still updates
#                           from the live mirrors afterwards
#   FREE_ONLY=1             main only: no non-free-firmware in apt sources
#   LINUX_REF=linux-7.3.y   kernel branch/tag from the stable tree (7.3 is the
#                           expected 2026 LTS; linux-6.18.y is the confirmed one)
#   MODSIGN=mldsa65         kernel module signing: mldsa44|mldsa65|mldsa87
#                           (post-quantum, kernel 7.0+), ecdsa, or off.
#                           Unsigned modules are refused. The private key is
#                           kept in keys/ - back it up, never ship it.
#   UBOOT_REF=v2026.10      U-Boot release tag
#   ATF_REF=lts-v2.14       TF-A long-term-support branch
#   ROOT_PASSWORD=miletos   root password baked into the image
#   FORCE_PASSWORD_CHANGE=1 root must choose a new password at first login
#                           (0 to skip, e.g. for unattended test machines)
#   ROOT_MB=2048            minimum root partition size in MiB
#   JOBS=N                  parallel make jobs (default: nproc)
#   PROFILE=standard        edition(s) from profiles/<name>/, comma-separated:
#                           research, trading, research,trading
#   PIP_UPDATE=1            research/ai: re-resolve the Python packages and
#                           rewrite the lock files (otherwise the locks are used)
#   AI_MODELS=gpt-oss-20b   ai: bake these models (names from models.txt) into
#                           the image; otherwise pull them on the device
#   CUDA_KEEP_TOOLKIT=1     cuda: keep the CUDA compiler (nvcc) on the image
#                           (kept anyway together with the research edition)
#   ISOLATE_CPUS=2-7        trading: isolate these CPUs at boot (isolcpus,
#                           nohz_full, rcu_nocbs). Machine-specific; without
#                           it CPUs are still fenced off at runtime.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${TARGET:-pinephone}"
DTB_REV="${DTB_REV:-1.2}"
SUITE="${SUITE:-trixie}"
MIRROR="${MIRROR:-http://deb.debian.org/debian}"
SECURITY_MIRROR="${SECURITY_MIRROR:-http://security.debian.org/debian-security}"
DEBIAN_SNAPSHOT="${DEBIAN_SNAPSHOT:-}"
FREE_ONLY="${FREE_ONLY:-0}"

# Pinned upstream versions (override via environment).
LINUX_URL="${LINUX_URL:-https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git}"
LINUX_REF="${LINUX_REF:-linux-7.3.y}"       # expected 2026 LTS; ML-DSA module signing
MODSIGN="${MODSIGN:-mldsa65}"
UBOOT_URL="${UBOOT_URL:-https://source.denx.de/u-boot/u-boot.git}"
UBOOT_REF="${UBOOT_REF:-v2026.10}"
ATF_URL="${ATF_URL:-https://git.trustedfirmware.org/TF-A/trusted-firmware-a.git}"
ATF_REF="${ATF_REF:-lts-v2.14}"
ROOT_PASSWORD="${ROOT_PASSWORD:-miletos}"
OS_NAME="ΜΙΛΗΤΟΣ"   # display name (Greek capitals; no accents in all-caps)
OS_ID="miletos"     # ASCII name for hostnames, files, WSL, kernel version
ROOT_MB="${ROOT_MB:-2048}"
FORCE_PASSWORD_CHANGE="${FORCE_PASSWORD_CHANGE:-1}"
JOBS="${JOBS:-$(nproc)}"
PROFILE="${PROFILE:-standard}"
PROFILES=()                      # active editions, in the order given
IFS=, read -r -a _p <<< "$PROFILE"
for _x in "${_p[@]}"; do [[ -n "$_x" && "$_x" != standard ]] && PROFILES+=("$_x"); done
unset _p _x
PIP_UPDATE="${PIP_UPDATE:-0}"
AI_MODELS="${AI_MODELS:-}"
CUDA_KEEP_TOOLKIT="${CUDA_KEEP_TOOLKIT:-0}"
NVIDIA_DIR="$ROOT/nvidia-open"
NVIDIA_URL="https://github.com/NVIDIA/open-gpu-kernel-modules"
ISOLATE_CPUS="${ISOLATE_CPUS:-}"
BOOT_MB=256

ATF_DIR="$ROOT/arm-trusted-firmware"
UBOOT_DIR="$ROOT/u-boot"
LINUX_DIR="$ROOT/linux"
OUT="$ROOT/out"
KEYS="$ROOT/keys"
# Debian tool root the kernel is built in: gives every host the same gcc and an
# OpenSSL (3.5+) that can make ML-DSA module signatures.
TOOLROOT="$ROOT/build/toolroot"
TOOL_PACKAGES="build-essential,bc,bison,flex,libssl-dev,libelf-dev,openssl,cpio,\
kmod,python3,rsync,gcc-aarch64-linux-gnu,libc6-dev-arm64-cross"
AARCH64_CROSS=aarch64-linux-gnu-

# Fixed partition identifiers so the kernel can find root without an initramfs.
PP_DISK_ID=7ba11c00                        # MBR disk id -> PARTUUID 7ba11c00-0N
PC_ESP_UUID=7ba11c00-0000-4000-8000-00000000e5f1
PC_ROOT_UUID=7ba11c00-0000-4000-8000-0000000000f5

DEB_PACKAGES="systemd-sysv,udev,dbus,apt,ca-certificates,debian-archive-keyring,\
iproute2,iputils-ping,systemd-resolved,libpam-systemd,dbus-user-session,kmod,procps,netbase,\
less,nano,sudo,console-setup"

log()  { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

usage() { sed -n '2,71p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0; }

set_target() {
  case "$TARGET" in
    pinephone)
      KARCH=arm64;  KSRCARCH=arm64; KCROSS=$AARCH64_CROSS
      DEB_ARCH=arm64; KIMAGE=Image
      DTB="sun50i-a64-pinephone-${DTB_REV}.dtb"
      ROOT_PARTUUID="${PP_DISK_ID}-02" ;;
    pc)
      KARCH=x86_64; KSRCARCH=x86;   KCROSS=""
      DEB_ARCH=amd64; KIMAGE=bzImage
      DTB=""
      ROOT_PARTUUID="$PC_ROOT_UUID" ;;
    *) die "unknown target '$TARGET' (use pinephone or pc)" ;;
  esac
  # Image variant: target plus every edition. Kernel variant: target plus only
  # the editions that change the kernel, so e.g. research reuses the pc kernel.
  local p kp=()
  VARIANT="$TARGET"
  for p in "${PROFILES[@]}"; do
    VARIANT+="-$p"
    if compgen -G "$ROOT/profiles/$p/kernel-*.frag" >/dev/null || [[ -f "$ROOT/profiles/$p/cmdline" ]]; then
      kp+=("$p")
    fi
  done
  KPROFILES=("${kp[@]}")
  KVARIANT="$TARGET"
  for p in "${KPROFILES[@]}"; do KVARIANT+="-$p"; done
  BUILD="$ROOT/build/$VARIANT"
  KBUILD="$ROOT/build/$KVARIANT/linux"
  MODSTAGE="$ROOT/build/$KVARIANT/modules"
  ROOTFS="$BUILD/rootfs"
  SYSROOT="$BUILD/sysroot"
  IMG="$OUT/miletos-$VARIANT.img"
}

check_env() {
  case "$ROOT" in
    /mnt/*) die "Run this from WSL's own filesystem (e.g. ~/miletos), not $ROOT" ;;
  esac
  local p
  for p in "${PROFILES[@]}"; do
    [[ -d "$ROOT/profiles/$p" ]] || die "no profile '$p' (expected $ROOT/profiles/$p)"
  done
  if has_profile cuda; then
    [[ $TARGET == pc ]] || die "the cuda edition is for x86_64 PCs only (-t pc)"
    [[ "$FREE_ONLY" != 1 ]] || die "the cuda edition installs NVIDIA's proprietary driver; it can't be combined with FREE_ONLY=1"
  fi
  if [[ -n "$ISOLATE_CPUS" && ${#KPROFILES[@]} -eq 0 ]]; then
    die "ISOLATE_CPUS needs a low-latency kernel: use PROFILE=trading"
  fi
  if [[ -n "$ISOLATE_CPUS" && ! "$ISOLATE_CPUS" =~ ^[0-9]+(-[0-9]+)?(,[0-9]+(-[0-9]+)?)*$ ]]; then
    die "ISOLATE_CPUS must be a CPU list such as 2-7 or 1,3,5-7"
  fi
  if [[ -n "${CONDA_PREFIX:-}" ]]; then
    die "A conda env is active ($CONDA_PREFIX). Run 'conda deactivate' (until no '(base)') and retry."
  fi
}

# --------------------------------------------------------------------------
# Host setup
# --------------------------------------------------------------------------

need_deps() {
  local t
  for t in gcc make git rsync bc bison flex cpio dtc python3 swig depmod \
           mmdebstrap mkfs.vfat mcopy mkfs.ext4 sfdisk openssl \
           "${AARCH64_CROSS}gcc"; do
    command -v "$t" >/dev/null || return 0
  done
  python3 -c 'import elftools, setuptools' 2>/dev/null || return 0
  [[ -n "$(debian_keyring)" ]] || return 0
  return 1
}

step_deps() {
  log "Installing host packages"
  sudo apt-get update
  sudo apt-get install -y \
    git make gcc bc bison flex swig cpio rsync kmod openssl \
    libssl-dev libgnutls28-dev libelf-dev device-tree-compiler \
    python3-dev python3-setuptools python3-pyelftools \
    dosfstools mtools e2fsprogs fdisk \
    mmdebstrap debian-archive-keyring gcc-aarch64-linux-gnu
  # arm64 emulation for building the PinePhone root filesystem
  sudo apt-get install -y qemu-user-static binfmt-support \
    || sudo apt-get install -y qemu-user-binfmt \
    || warn "could not install qemu user emulation (needed for -t pinephone rootfs)"
  # only for './prep.sh -t pc run'
  sudo apt-get install -y qemu-system-x86 ovmf \
    || warn "could not install qemu-system-x86/ovmf (only needed for 'run')"
}

debian_keyring() {
  local k
  for k in /usr/share/keyrings/debian-archive-keyring.pgp \
           /usr/share/keyrings/debian-archive-keyring.gpg; do
    [[ -f "$k" ]] && { echo "$k"; return; }
  done
}

binfmt_ok() { # an enabled kernel handler runs arm64 programs through qemu
  local f
  for f in /proc/sys/fs/binfmt_misc/*; do
    [[ -f $f && $f != */register && $f != */status ]] || continue
    if grep -qx enabled "$f" 2>/dev/null && grep -q '^interpreter .*aarch64' "$f" 2>/dev/null; then
      return 0
    fi
  done
  return 1
}

ensure_binfmt() {
  local bm=/proc/sys/fs/binfmt_misc conf line
  if [[ -d $bm ]] && ! mountpoint -q $bm; then
    sudo mount -t binfmt_misc binfmt_misc $bm || true
  fi
  binfmt_ok && return 0
  sudo update-binfmts --enable qemu-aarch64 2>/dev/null \
    || sudo systemctl restart systemd-binfmt 2>/dev/null || true
  binfmt_ok && return 0
  # Without systemd (common in WSL) nothing loads qemu's registration at boot:
  # register it directly from qemu's own binfmt.d file.
  for conf in /usr/lib/binfmt.d/qemu-aarch64*.conf; do
    [[ -f $conf ]] || continue
    line="$(grep -m1 '^:' "$conf")" || continue
    echo "  registering arm64 emulation from $conf"
    printf '%s\n' "$line" | sudo tee "$bm/register" >/dev/null || true
  done
  binfmt_ok && return 0
  if ! compgen -G '/usr/lib/binfmt.d/qemu-aarch64*.conf' >/dev/null; then
    die "arm64 emulation isn't installed: sudo apt install qemu-user-static (or qemu-user-binfmt), then retry"
  fi
  die "arm64 programs can't run here (qemu binfmt not registered).
In WSL: add '[boot]' and 'systemd=true' to /etc/wsl.conf, run 'wsl --shutdown'
from Windows, reopen WSL and retry."
}

read_list() { # file -> non-empty, comment-stripped lines
  sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$1" | grep -v '^$' || true
}

list_csv() { # file -> comma-separated list (empty if file missing)
  [[ -f "$1" ]] && read_list "$1" | paste -sd, - || true
}

debstrap() { # dest packages(csv) [arch]
  local dest="$1" pkgs="$2" arch="${3:-$DEB_ARCH}" keyring
  keyring="$(debian_keyring)"
  [[ -n "$keyring" ]] || die "Debian archive keyring missing; run './prep.sh deps'"
  if [[ $arch == arm64 ]]; then ensure_binfmt; fi
  safe_rm "$dest"
  mkdir -p "$(dirname "$dest")"   # mmdebstrap needs the parent folder to exist
  local mirror="$MIRROR" security="$SECURITY_MIRROR" opts=() lines=()
  if [[ -n "$DEBIAN_SNAPSHOT" ]]; then
    mirror="https://snapshot.debian.org/archive/debian/$DEBIAN_SNAPSHOT"
    security="https://snapshot.debian.org/archive/debian-security/$DEBIAN_SNAPSHOT"
    opts+=(--aptopt='Acquire::Check-Valid-Until "false"')
    echo "  using Debian snapshot $DEBIAN_SNAPSHOT"
  fi
  mapfile -t lines < <(apt_lines "$mirror" "$security")
  sudo mmdebstrap --arch="$arch" --variant=minbase --format=directory \
    --keyring="$keyring" --include="$pkgs" "${opts[@]}" \
    "$SUITE" "$dest" "${lines[@]}"
}

components() {
  if [[ "$FREE_ONLY" == 1 ]]; then echo main; else echo "main non-free-firmware"; fi
}

apt_lines() { # mirror security -> sources.list content
  local c; c="$(components)"
  printf 'deb %s %s %s\ndeb %s %s-updates %s\ndeb %s %s-security %s\n' \
    "$1" "$SUITE" "$c" "$1" "$SUITE" "$c" "$2" "$SUITE" "$c"
}

mounts_under() { # dir -> every mount point at or below dir, deepest first
  local d; d="$(realpath -m "$1")"
  findmnt -rn -o TARGET | awk -v d="$d" '$0==d || index($0, d"/")==1' | sort -r
}

unmount_under() { # dir : lazily unmount everything mounted at or below dir
  local m
  while read -r m; do
    if [[ -n "$m" ]]; then sudo umount -l "$m" 2>/dev/null || true; fi
  done < <(mounts_under "$1")
}

# Delete a tree only once nothing is mounted inside it. Essential: the tool root
# bind-mounts this whole project, and 'rm --one-file-system' does NOT stop at a
# bind mount of the same filesystem.
safe_rm() {
  local dir="$1"
  [[ -e "$dir" ]] || return 0
  unmount_under "$dir"
  [[ -z "$(mounts_under "$dir")" ]] || die "refusing to delete $dir: something is still mounted inside it"
  sudo rm -rf --one-file-system "$dir"
}

cleanup_mounts() { unmount_under "$ROOT/build"; }
trap cleanup_mounts EXIT

sync_repo() { # dir url ref : clone or move an existing checkout to url@ref
  local dir="$1" url="$2" ref="$3" name; name="$(basename "$dir")"
  if [[ ! -d "$dir/.git" ]]; then
    echo "  $name: cloning $ref"
    git -c core.autocrlf=false clone --depth 1 --branch "$ref" "$url" "$dir"
  else
    git -C "$dir" config core.autocrlf false
    git -C "$dir" remote set-url origin "$url"
    echo "  $name: updating to $ref"
    if git -C "$dir" fetch --depth 1 origin "$ref"; then
      git -C "$dir" -c advice.detachedHead=false checkout --detach FETCH_HEAD \
        || die "$name: could not switch to $ref (local changes? see 'git -C $dir status')"
    else
      warn "$name: could not fetch $ref (offline?); building the existing checkout"
    fi
  fi
  if [[ -f "$dir/.gitmodules" ]]; then
    git -C "$dir" submodule update --init --recursive --depth 1
  fi
  echo "  $name at $(git -C "$dir" describe --tags --always 2>/dev/null) ($(git -C "$dir" rev-parse --short=12 HEAD))"
}

# --------------------------------------------------------------------------
# Sources and bootloader (PinePhone)
# --------------------------------------------------------------------------

step_fetch() {
  log "Fetching pinned sources"
  sync_repo "$LINUX_DIR" "$LINUX_URL" "$LINUX_REF"
  if [[ $TARGET == pinephone ]]; then
    sync_repo "$ATF_DIR" "$ATF_URL" "$ATF_REF"
    sync_repo "$UBOOT_DIR" "$UBOOT_URL" "$UBOOT_REF"
  fi
  if has_profile cuda; then
    sync_repo "$NVIDIA_DIR" "$NVIDIA_URL" "$(profile_var cuda NVIDIA_VERSION)"
  fi
}

step_atf() {
  [[ $TARGET == pinephone ]] || { echo "  (atf not needed for $TARGET)"; return; }
  log "Building TF-A BL31"
  make -C "$ATF_DIR" -j"$JOBS" CROSS_COMPILE=$AARCH64_CROSS PLAT=sun50i_a64 DEBUG=0 bl31
}

step_uboot() {
  [[ $TARGET == pinephone ]] || { echo "  (uboot not needed for $TARGET)"; return; }
  log "Building U-Boot"
  local bl31="$ATF_DIR/build/sun50i_a64/release/bl31.bin"
  [[ -f "$bl31" ]] || die "bl31.bin not found; run './prep.sh atf' first"
  make -C "$UBOOT_DIR" CROSS_COMPILE=$AARCH64_CROSS pinephone_defconfig
  make -C "$UBOOT_DIR" -j"$JOBS" CROSS_COMPILE=$AARCH64_CROSS BL31="$bl31" SCP=/dev/null
}

# --------------------------------------------------------------------------
# Kernel
# --------------------------------------------------------------------------

toolroot_stamp() { echo "$SUITE $TOOL_PACKAGES" | sha256sum | cut -d' ' -f1; }

ensure_toolroot() {
  [[ "$(dpkg --print-architecture 2>/dev/null)" == amd64 ]] \
    || die "the kernel tool root needs an x86_64 (amd64) build host"
  if [[ "$(cat "$TOOLROOT/.miletos-stamp" 2>/dev/null)" != "$(toolroot_stamp)" ]]; then
    log "Building the kernel tool root (Debian $SUITE: gcc, cross-gcc, OpenSSL)"
    debstrap "$TOOLROOT" "$TOOL_PACKAGES" amd64
    toolroot_stamp | sudo tee "$TOOLROOT/.miletos-stamp" >/dev/null
  fi
}

toolroot_mount() { # make this project visible inside the tool root at the same path
  unmount_under "$TOOLROOT"
  sudo mkdir -p "$TOOLROOT$ROOT"
  sudo mount --bind "$ROOT" "$TOOLROOT$ROOT"
  sudo mount --make-private "$TOOLROOT$ROOT"
  sudo mount --bind /dev "$TOOLROOT/dev"
  sudo mount -t proc proc "$TOOLROOT/proc"
}

toolrun() { # run a command in the tool root as you (files stay owned by you)
  sudo chroot --userspec="$(id -u):$(id -g)" "$TOOLROOT" /usr/bin/env -i \
    PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/tmp LANG=C.UTF-8 "$@"
}

kmake() { toolrun make -C "$LINUX_DIR" O="$KBUILD" ARCH="$KARCH" CROSS_COMPILE="$KCROSS" "$@"; }

modsign_fragment() { # req-file : append module-signing options
  local type
  case "$MODSIGN" in
    off) return 0 ;;
    mldsa44|mldsa65|mldsa87)
      type="MLDSA_${MODSIGN#mldsa}"
      grep -q "^config MODULE_SIG_KEY_TYPE_$type\$" "$LINUX_DIR/certs/Kconfig" \
        || die "kernel $LINUX_REF has no ML-DSA module signing (needs 7.0+).
Use a newer LINUX_REF, or MODSIGN=ecdsa for a classical signature." ;;
    ecdsa) type=ECDSA ;;
    *) die "MODSIGN must be mldsa44, mldsa65, mldsa87, ecdsa or off" ;;
  esac
  cat >> "$1" <<EOF
CONFIG_MODULES=y
CONFIG_MODULE_SIG=y
CONFIG_MODULE_SIG_FORCE=y
CONFIG_MODULE_SIG_ALL=y
CONFIG_MODULE_SIG_KEY="certs/signing_key.pem"
CONFIG_MODULE_SIG_KEY_TYPE_$type=y
EOF
}

profile_files() { # name -> path of that file in each active edition that has it
  local p
  for p in "${PROFILES[@]}"; do
    if [[ -f "$ROOT/profiles/$p/$1" ]]; then echo "$ROOT/profiles/$p/$1"; fi
  done
}

has_profile() { # name -> true if that edition is active
  local p
  for p in "${PROFILES[@]}"; do [[ $p == "$1" ]] && return 0; done
  return 1
}

profile_var() { # edition variable -> value from profiles/<edition>/versions
  # shellcheck source=/dev/null
  ( set +u; . "$ROOT/profiles/$1/versions"; echo "${!2}" )
}

profile_cmdline() { # extra kernel arguments from the editions and ISOLATE_CPUS
  local args="" f
  while read -r f; do
    [[ -n "$f" ]] && args+="$(read_list "$f" | tr '\n' ' ') "
  done < <(profile_files cmdline)
  if [[ -n "$ISOLATE_CPUS" && ${#KPROFILES[@]} -gt 0 ]]; then
    args+="isolcpus=domain,managed_irq,$ISOLATE_CPUS nohz_full=$ISOLATE_CPUS rcu_nocbs=$ISOLATE_CPUS"
  fi
  echo "$args" | xargs -n1 | awk '!seen[$0]++' | xargs   # trim, de-duplicate
}

write_fragments() { # req opt
  local req="$1" opt="$2"
  # Needed by systemd/Debian on every target
  cat > "$req" <<EOF
CONFIG_LOCALVERSION="-miletos"
CONFIG_DEVTMPFS=y
CONFIG_CGROUPS=y
CONFIG_INOTIFY_USER=y
CONFIG_SIGNALFD=y
CONFIG_TIMERFD=y
CONFIG_EPOLL=y
CONFIG_FHANDLE=y
CONFIG_UNIX=y
CONFIG_TMPFS=y
CONFIG_TMPFS_POSIX_ACL=y
CONFIG_EXT4_FS=y
CONFIG_VFAT_FS=y
EOF
  cat > "$opt" <<EOF
CONFIG_AUTOFS_FS=y
CONFIG_SECCOMP=y
EOF
  if [[ $TARGET == pinephone ]]; then
    cat >> "$req" <<EOF
CONFIG_ARCH_SUNXI=y
CONFIG_MMC_SUNXI=y
CONFIG_SUNXI_RSB=y
CONFIG_MFD_AXP20X_RSB=y
CONFIG_REGULATOR_AXP20X=y
CONFIG_SERIAL_8250_DW=y
EOF
    cat >> "$opt" <<EOF
CONFIG_DRM_SUN4I=m
CONFIG_DRM_SUN6I_DSI=m
CONFIG_PHY_SUN6I_MIPI_DPHY=m
CONFIG_DRM_PANEL_SITRONIX_ST7703=m
CONFIG_PWM_SUN4I=m
CONFIG_BACKLIGHT_PWM=m
CONFIG_FRAMEBUFFER_CONSOLE=y
EOF
  else
    cat >> "$req" <<EOF
CONFIG_EFI=y
CONFIG_EFI_STUB=y
CONFIG_CMDLINE_BOOL=y
CONFIG_CMDLINE="$(echo "root=PARTUUID=$ROOT_PARTUUID rootwait rw console=tty0 console=ttyS0,115200 $(profile_cmdline)" | xargs)"
CONFIG_BLK_DEV_NVME=y
CONFIG_SATA_AHCI=y
CONFIG_USB_XHCI_HCD=y
CONFIG_USB_STORAGE=y
CONFIG_USB_UAS=y
CONFIG_VIRTIO_PCI=y
CONFIG_VIRTIO_BLK=y
EOF
    cat >> "$opt" <<EOF
CONFIG_DRM_SIMPLEDRM=y
CONFIG_SYSFB_SIMPLEFB=y
CONFIG_FRAMEBUFFER_CONSOLE=y
CONFIG_VIRTIO_NET=y
CONFIG_E1000E=y
CONFIG_R8169=m
CONFIG_IGC=m
CONFIG_DRM_AMDGPU=m
CONFIG_DRM_NOUVEAU=m
CONFIG_DRM_XE=m
EOF
  fi
  local f
  while read -r f; do [[ -n "$f" ]] && read_list "$f" >> "$req"; done \
    < <(profile_files kernel-required.frag; profile_files "kernel-required.$TARGET.frag")
  while read -r f; do [[ -n "$f" ]] && read_list "$f" >> "$opt"; done \
    < <(profile_files kernel-optional.frag; profile_files "kernel-optional.$TARGET.frag")
  return 0
}

step_kernel() {
  log "Configuring and building the kernel for $TARGET"
  [[ -d "$LINUX_DIR" ]] || die "no kernel source; run './prep.sh fetch' first"
  # Out-of-tree builds need a clean source tree (earlier versions built in-tree).
  if [[ -f "$LINUX_DIR/.config" ]]; then
    make -C "$LINUX_DIR" ARCH=arm64 mrproper
  fi
  ensure_toolroot
  toolroot_mount
  mkdir -p "$KBUILD"
  kmake defconfig

  if [[ $TARGET == pinephone ]]; then
    # Drop every other arm64 SoC family: much faster build, fewer modules.
    local p
    while read -r p; do
      [[ $p == ARCH_SUNXI ]] || "$LINUX_DIR/scripts/config" --file "$KBUILD/.config" -d "$p"
    done < <(sed -n 's/^config \(ARCH_[A-Z0-9_]*\)[[:space:]]*$/\1/p' \
               "$LINUX_DIR/arch/arm64/Kconfig.platforms")
  fi

  local kdir; kdir="$(dirname "$KBUILD")"
  local req="$kdir/required.frag" opt="$kdir/optional.frag"
  write_fragments "$req" "$opt"
  modsign_fragment "$req"
  (cd "$LINUX_DIR" && ARCH="$KARCH" scripts/kconfig/merge_config.sh -m -O "$KBUILD" \
      "$KBUILD/.config" "$req" "$opt" >/dev/null)
  kmake olddefconfig

  local line missing=0
  while IFS= read -r line; do
    grep -qxF "$line" "$KBUILD/.config" || { echo "  missing: $line"; missing=1; }
  done < "$req"
  [[ $missing -eq 0 ]] || die "Required kernel options did not stick (see above)"
  while IFS= read -r line; do
    grep -qxF "$line" "$KBUILD/.config" || warn "optional option not set: $line"
  done < "$opt"

  # Reuse one persistent signing key per target and algorithm, so modules you
  # build later (e.g. an out-of-tree Wi-Fi driver) can be signed with it too.
  local key="$KEYS/modsign-$TARGET-$MODSIGN.pem"
  rm -f "$KBUILD/certs/signing_key.pem" "$KBUILD/certs/signing_key.x509"
  if [[ $MODSIGN != off && -f "$key" ]]; then
    mkdir -p "$KBUILD/certs"
    cp "$key" "$KBUILD/certs/signing_key.pem"
  fi

  local targets=("$KIMAGE" modules)
  [[ -n "$DTB" ]] && targets+=("allwinner/$DTB")
  kmake -j"$JOBS" "${targets[@]}"

  rm -rf "$MODSTAGE"
  kmake INSTALL_MOD_PATH="$MODSTAGE" INSTALL_MOD_STRIP=1 modules_install >/dev/null

  if [[ $MODSIGN != off ]]; then
    if [[ ! -f "$key" ]]; then
      (umask 077; mkdir -p "$KEYS"; cp "$KBUILD/certs/signing_key.pem" "$key")
      echo "  new module signing key saved to $key - back it up, never ship it"
    fi
    echo "  modules signed with: $(toolrun openssl x509 -in "$key" -noout -text \
      | sed -n 's/^ *Public Key Algorithm: *//p' | head -1)"
  fi
  if has_profile cuda; then nvidia_modules; fi
  unmount_under "$TOOLROOT"
}

# NVIDIA's open-source kernel modules, built against this kernel in the tool
# root and signed with the same module key (the kernel refuses unsigned ones).
nvidia_modules() {
  local v out="$BUILD/nvidia-modules" extra=()
  v="$(profile_var cuda NVIDIA_VERSION)"
  [[ -d "$NVIDIA_DIR" ]] || die "no NVIDIA module source; run './prep.sh fetch'"
  log "Building NVIDIA open kernel modules $v for this kernel"
  if grep -qx 'CONFIG_PREEMPT_RT=y' "$KBUILD/.config"; then
    warn "real-time kernel: NVIDIA does not support PREEMPT_RT; building anyway (test carefully)"
    extra=(IGNORE_PREEMPT_RT_PRESENCE=1)
  fi
  [[ $MODSIGN != off ]] || warn "MODSIGN=off: NVIDIA modules are not signed"
  rm -rf "$out"
  toolrun make -C "$NVIDIA_DIR" -j"$JOBS" modules SYSSRC="$LINUX_DIR" SYSOUT="$KBUILD" "${extra[@]}"
  toolrun make -C "$NVIDIA_DIR" modules_install SYSSRC="$LINUX_DIR" SYSOUT="$KBUILD" \
    INSTALL_MOD_PATH="$out" INSTALL_MOD_DIR=updates INSTALL_MOD_STRIP=1 "${extra[@]}" >/dev/null
  local ko n=0
  while read -r ko; do
    n=$((n + 1))
    if [[ $MODSIGN != off ]] && ! tail -c 28 "$ko" | grep -q 'Module signature appended'; then
      die "NVIDIA module $(basename "$ko") is not signed"
    fi
  done < <(find "$out" -name '*.ko')
  (( n > 0 )) || die "no NVIDIA modules were built"
  echo "  $n NVIDIA modules built$([[ $MODSIGN != off ]] && echo " and signed ($MODSIGN)")"
}

# --------------------------------------------------------------------------
# Debian root filesystem
# --------------------------------------------------------------------------

step_rootfs() {
  log "Building Debian $SUITE ($DEB_ARCH) root filesystem"
  [[ -d "$MODSTAGE/lib/modules" ]] || die "no kernel modules staged; run './prep.sh -t $TARGET kernel' first"
  local pkgs="$DEB_PACKAGES" extra
  extra="$(all_packages_csv)"
  [[ -n "$extra" ]] && pkgs+=",$extra" && echo "  extra packages: $extra"
  debstrap "$ROOTFS" "$pkgs"

  local R="$ROOTFS"
  # The device itself always updates from the live mirrors.
  apt_lines "$MIRROR" "$SECURITY_MIRROR" | sudo tee "$R/etc/apt/sources.list" >/dev/null
  sudo rm -f "$R/etc/apt/apt.conf.d/99mmdebstrap"
  # Text console: UTF-8 with a font that has Greek letters (for ΜΙΛΗΤΟΣ).
  sudo tee "$R/etc/default/console-setup" >/dev/null <<'EOF'
ACTIVE_CONSOLES="/dev/tty[1-6]"
CHARMAP="UTF-8"
CODESET="Greek"
FONTFACE="Fixed"
FONTSIZE="8x16"
EOF
  echo miletos | sudo tee "$R/etc/hostname" >/dev/null
  printf '127.0.0.1\tlocalhost\n127.0.1.1\tmiletos\n' | sudo tee "$R/etc/hosts" >/dev/null
  printf 'PARTUUID=%s\t/\text4\tdefaults,errors=remount-ro\t0 1\n' "$ROOT_PARTUUID" \
    | sudo tee "$R/etc/fstab" >/dev/null

  # Wired networking via DHCP
  sudo mkdir -p "$R/etc/systemd/network"
  printf '[Match]\nName=en* eth*\n\n[Network]\nDHCP=yes\n' \
    | sudo tee "$R/etc/systemd/network/20-wired.network" >/dev/null
  sudo systemctl --root="$R" enable systemd-networkd systemd-resolved >/dev/null

  # Root password
  local hash; hash="$(openssl passwd -6 "$ROOT_PASSWORD")"
  sudo sed -i "s|^root:[^:]*:|root:${hash}:|" "$R/etc/shadow"
  # Force a new password at first login (field 3 = 0), unless asked not to.
  if [[ "$FORCE_PASSWORD_CHANGE" == 1 ]]; then
    sudo sed -i 's|^\(root:[^:]*\):[^:]*:|\1:0:|' "$R/etc/shadow"
  fi

  # Kernel modules (owned by root)
  sudo mkdir -p "$R/usr/lib/modules"
  sudo cp -r "$MODSTAGE/lib/modules/." "$R/usr/lib/modules/"
  sudo rm -f "$R"/usr/lib/modules/*/build "$R"/usr/lib/modules/*/source

  if has_profile cuda; then
    local kver nv="$BUILD/nvidia-modules"
    kver="$(cat "$KBUILD/include/config/kernel.release")"
    [[ -d "$nv/lib/modules/$kver/updates" ]] || die "NVIDIA modules missing; run the kernel step with PROFILE including cuda"
    sudo mkdir -p "$R/usr/lib/modules/$kver"
    sudo cp -r "$nv/lib/modules/$kver/updates" "$R/usr/lib/modules/$kver/"
    sudo depmod -b "$R" "$kver"
  fi

  # Edition scripts: every setup-rootfs.sh (lowest priority number first),
  # then every finish-rootfs.sh.
  local f scripts=()
  mapfile -t scripts < <(ordered_profile_files setup-rootfs.sh; ordered_profile_files finish-rootfs.sh)
  for f in "${scripts[@]}"; do
    [[ -n "$f" ]] && rootfs_setup "$f"
  done
  return 0
}

ordered_profile_files() { # name -> matching edition files, by profiles/<e>/priority
  local f pr
  while read -r f; do
    [[ -n "$f" ]] || continue
    pr=50
    [[ -f "$(dirname "$f")/priority" ]] && pr="$(head -1 "$(dirname "$f")/priority")"
    printf '%03d %s\n' "$pr" "$f"
  done < <(profile_files "$1") | sort -n | cut -d' ' -f2-
}

# Run an edition's setup script inside the new root filesystem, with network
# access, the edition's folder at /miletos-profile and a pip download cache.
rootfs_setup() {
  local script="$1" dir name R="$ROOTFS" rc=0
  dir="$(dirname "$script")"; name="$(basename "$dir")"
  log "Edition '$name': $(basename "$script") inside the root filesystem"
  [[ $DEB_ARCH == arm64 ]] && ensure_binfmt
  local cache="$ROOT/build/pip-cache-$DEB_ARCH"
  mkdir -p "$cache"
  sudo mkdir -p "$R/miletos-profile" "$R/root/.cache/pip"
  sudo mount --bind "$dir" "$R/miletos-profile"
  sudo mount --bind "$cache" "$R/root/.cache/pip"
  sudo mount --bind /dev "$R/dev"
  sudo mount -t proc proc "$R/proc"
  sudo mv "$R/etc/resolv.conf" "$R/etc/resolv.conf.miletos-save" 2>/dev/null || true
  sudo cp -L /etc/resolv.conf "$R/etc/resolv.conf"
  sudo chroot "$R" /usr/bin/env -i \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root LANG=C.UTF-8 \
    TARGET="$TARGET" DEB_ARCH="$DEB_ARCH" PIP_UPDATE="$PIP_UPDATE" \
    MILETOS_PROFILES="$(IFS=,; echo "${PROFILES[*]}")" CUDA_KEEP_TOOLKIT="$CUDA_KEEP_TOOLKIT" \
    /bin/bash "/miletos-profile/$(basename "$script")" || rc=$?
  sudo rm -f "$R/etc/resolv.conf"
  sudo mv "$R/etc/resolv.conf.miletos-save" "$R/etc/resolv.conf" 2>/dev/null || true
  unmount_under "$R"
  sudo rmdir "$R/miletos-profile" 2>/dev/null || true
  sudo chown -R "$(id -u):$(id -g)" "$dir" "$cache"   # lock files written by root
  [[ $rc -eq 0 ]] || die "edition '$name' setup failed (exit $rc)"
}

# --------------------------------------------------------------------------
# Your code and files
# --------------------------------------------------------------------------

all_packages_csv() { # edition packages + your packages.txt
  { profile_files packages.txt | while read -r f; do read_list "$f"; done
    if [[ "$FREE_ONLY" != 1 ]]; then
      profile_files packages-nonfree.txt | while read -r f; do read_list "$f"; done
    fi
    if [[ -f "$ROOT/packages.txt" ]]; then read_list "$ROOT/packages.txt"; fi
  } | awk '!seen[$0]++' | paste -sd, -
}

sysroot_stamp() { # what the build root was made from
  { echo "$SUITE $DEB_ARCH"; all_packages_csv; cat "$ROOT/dev-packages.txt" 2>/dev/null || true; } \
    | sha256sum | cut -d' ' -f1
}

step_sysroot() {
  log "Building the $TARGET build root (Debian $SUITE $DEB_ARCH + build-essential)"
  local pkgs="build-essential" extra
  for extra in "$(all_packages_csv)" "$(list_csv "$ROOT/dev-packages.txt")"; do
    if [[ -n "$extra" ]]; then pkgs+=",$extra"; fi
  done
  echo "  packages: $pkgs"
  debstrap "$SYSROOT" "$pkgs"
  sysroot_stamp | sudo tee "$SYSROOT/.miletos-stamp" >/dev/null
}

chroot_run() { # run a command inside the build root with /dev and /proc available
  sudo mount --bind /dev "$SYSROOT/dev"
  sudo mount -t proc proc "$SYSROOT/proc"
  local rc=0
  sudo chroot "$SYSROOT" /usr/bin/env -i \
    PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root \
    TARGET="$TARGET" DEB_ARCH="$DEB_ARCH" "$@" || rc=$?
  unmount_under "$SYSROOT"
  return $rc
}

step_apps() {
  [[ -d "$ROOTFS/etc" ]] || die "missing root filesystem; run the rootfs step"
  [[ -d "$ROOT/src" ]] || { echo "  no src/ directory, nothing to build"; return; }
  if [[ "$(cat "$SYSROOT/.miletos-stamp" 2>/dev/null)" != "$(sysroot_stamp)" ]]; then
    step_sysroot   # missing, or package lists changed
  fi
  local d name
  for d in "$ROOT"/src/*/; do
    [[ -d "$d" ]] || continue
    name="$(basename "$d")"
    [[ -f "$d/Makefile" ]] || { warn "skipping src/$name (no Makefile)"; continue; }
    log "Building src/$name for $TARGET (inside the build root)"
    sudo rm -rf "$SYSROOT/build/$name" "$SYSROOT/staging"
    sudo mkdir -p "$SYSROOT/build/$name" "$SYSROOT/staging"
    sudo cp -r "$d." "$SYSROOT/build/$name/"
    chroot_run /bin/sh -c "cd /build/$name && make -j$JOBS PREFIX=/usr/local \
      && make install DESTDIR=/staging PREFIX=/usr/local"
    sudo cp -a "$SYSROOT/staging/." "$ROOTFS/"
  done
}

step_overlay() {
  [[ -d "$ROOTFS/etc" ]] || die "missing root filesystem; run the rootfs step"
  local o
  local prof=() p
  for p in "${PROFILES[@]}"; do prof+=("$ROOT/profiles/$p/overlay"); done
  for o in "${prof[@]}" "$ROOT/overlay" "$ROOT/overlay.$TARGET"; do
    [[ -d "$o" ]] || continue
    log "Applying ${o#"$ROOT"/}/"
    sudo cp -r --preserve=mode "$o/." "$ROOTFS/"
    # Configuration under /etc never needs execute bits (systemd warns about
    # them); they can creep in through Windows or Git checkouts.
    if [[ -d "$o/etc" ]]; then
      local rel
      while IFS= read -r rel; do
        sudo chmod a-x "$ROOTFS/etc/$rel"
      done < <(find "$o/etc" -type f -printf '%P\n')
    fi
  done
  local units=() lst lists=()
  mapfile -t lists < <(profile_files enable.txt)
  lists+=("$ROOT/enable.txt")
  for lst in "${lists[@]}"; do
    if [[ -n "$lst" && -f "$lst" ]]; then mapfile -t -O "${#units[@]}" units < <(read_list "$lst"); fi
  done
  if (( ${#units[@]} )); then
    echo "  enabling: ${units[*]}"
    sudo systemctl --root="$ROOTFS" enable "${units[@]}"
  fi
  bake_models
}

# --------------------------------------------------------------------------
# Disk image
# --------------------------------------------------------------------------

step_image() {
  log "Assembling $IMG"
  local kimg="$KBUILD/arch/$KSRCARCH/boot/$KIMAGE"
  [[ -f "$kimg" ]] || die "missing $kimg; run the kernel step"
  [[ -d "$ROOTFS/etc" ]] || die "missing root filesystem; run the rootfs step"
  local work="$BUILD/img"
  rm -rf "$work"; mkdir -p "$work" "$OUT"
  export MTOOLS_SKIP_CHECK=1

  # Boot partition (FAT32)
  local boot="$work/boot.img"
  mkfs.vfat -F 32 -n MILETOSBOOT -C "$boot" $((BOOT_MB * 1024)) >/dev/null
  if [[ $TARGET == pinephone ]]; then
    local spl="$UBOOT_DIR/u-boot-sunxi-with-spl.bin"
    local dtb="$KBUILD/arch/arm64/boot/dts/allwinner/$DTB"
    [[ -f "$spl" ]] || die "missing $spl; run the uboot step"
    [[ -f "$dtb" ]] || die "missing $dtb; run the kernel step"
    cat > "$work/extlinux.conf" <<EOF
LABEL miletos
  KERNEL /Image
  FDT /$DTB
  APPEND $(echo "root=PARTUUID=$ROOT_PARTUUID rootwait rw console=tty0 console=ttyS0,115200 $(profile_cmdline)" | xargs)
EOF
    mcopy -i "$boot" "$kimg" "$dtb" ::/
    mmd   -i "$boot" ::/extlinux
    mcopy -i "$boot" "$work/extlinux.conf" ::/extlinux/
  else
    mmd   -i "$boot" ::/EFI ::/EFI/BOOT
    mcopy -i "$boot" "$kimg" ::/EFI/BOOT/BOOTX64.EFI
  fi

  # Root partition (ext4, filled straight from the rootfs directory)
  local used_mb root_mb
  used_mb="$(sudo du -sm "$ROOTFS" | cut -f1)"
  root_mb=$(( used_mb * 5 / 4 + 300 ))
  (( root_mb < ROOT_MB )) && root_mb=$ROOT_MB
  local rootimg="$work/root.img"
  truncate -s "${root_mb}M" "$rootimg"
  sudo mkfs.ext4 -q -F -L "$OS_NAME" -d "$ROOTFS" "$rootimg"

  # Whole disk
  local total_mb=$(( 1 + BOOT_MB + root_mb + 1 ))
  local boot_start=2048 boot_sectors=$(( BOOT_MB * 2048 ))
  local root_start=$(( boot_start + boot_sectors ))
  rm -f "$IMG"
  truncate -s "${total_mb}M" "$IMG"
  if [[ $TARGET == pinephone ]]; then
    sfdisk --quiet "$IMG" <<EOF
label: dos
label-id: 0x$PP_DISK_ID
start=$boot_start, size=$boot_sectors, type=c, bootable
start=$root_start, type=83
EOF
  else
    sfdisk --quiet "$IMG" <<EOF
label: gpt
start=$boot_start, size=$boot_sectors, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, uuid=$PC_ESP_UUID, name="ESP"
start=$root_start, size=$(( root_mb * 2048 )), type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, uuid=$PC_ROOT_UUID, name="miletos"
EOF
  fi
  dd if="$boot"    of="$IMG" bs=1M seek=1 conv=notrunc status=none
  dd if="$rootimg" of="$IMG" bs=1M seek=$(( 1 + BOOT_MB )) conv=notrunc status=none
  if [[ $TARGET == pinephone ]]; then
    dd if="$UBOOT_DIR/u-boot-sunxi-with-spl.bin" of="$IMG" bs=1024 seek=8 conv=notrunc status=none
  fi
  rm -rf "$work"
  write_manifest

  log "Done: $IMG ($(du -h --apparent-size "$IMG" | cut -f1))"
  if [[ "$FORCE_PASSWORD_CHANGE" == 1 ]]; then
    echo "  Log in as root / '$ROOT_PASSWORD'; you'll be asked to choose a new password."
  else
    echo "  Log in as root / '$ROOT_PASSWORD' and change it with 'passwd'."
  fi
}

repo_line() { # dir -> "name url ref commit"
  local d="$1"
  [[ -d "$d/.git" ]] || return 0
  printf '%-22s %s %s\n' "$(basename "$d")" \
    "$(git -C "$d" remote get-url origin)" "$(git -C "$d" rev-parse HEAD)"
}

write_manifest() {
  local m="$OUT/miletos-$VARIANT.manifest"
  {
    echo "# $OS_NAME ($OS_ID) $VARIANT image manifest"
    echo "built:            $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "debian:           $SUITE $DEB_ARCH ($(components))"
    echo "debian snapshot:  ${DEBIAN_SNAPSHOT:-none (live mirrors; rebuild with DEBIAN_SNAPSHOT=$(date -u +%Y%m%dT%H%M%SZ))}"
    echo "kernel release:   $(cat "$KBUILD/include/config/kernel.release" 2>/dev/null || echo unknown)"
    echo "module signing:   $MODSIGN"
    echo "editions:         ${PROFILES[*]:-standard}"
    echo "baked models:     ${AI_MODELS:-none}"
    if has_profile cuda; then
      echo "NVIDIA driver:    $(profile_var cuda NVIDIA_VERSION) (open kernel modules, signed; proprietary user space)"
      echo "CUDA:             $(profile_var cuda CUDA_VERSION)"
    fi
    echo "boot arguments:   $(profile_cmdline)"
    echo
    echo "## source repositories (name url commit)"
    repo_line "$LINUX_DIR"
    if [[ $TARGET == pinephone ]]; then repo_line "$ATF_DIR"; repo_line "$UBOOT_DIR"; fi
    if has_profile cuda; then repo_line "$NVIDIA_DIR"; fi
    echo
    echo "## your apps"
    local d
    for d in "$ROOT"/src/*/; do [[ -d "$d" ]] && echo "$(basename "$d")"; done
    echo
    echo "## Debian packages in the image (name version)"
    dpkg-query --admindir="$ROOTFS/var/lib/dpkg" -W -f '${Package} ${Version}\n' | sort
  } > "$m"
  echo "  manifest: $m"
}

# --------------------------------------------------------------------------
# GPL source bundle
# --------------------------------------------------------------------------

step_sources() {
  log "Bundling corresponding sources for $TARGET"
  local m="$OUT/miletos-$VARIANT.manifest"
  [[ -f "$m" ]] || die "no manifest; build the image first"
  local work="$BUILD/sources" name="miletos-$VARIANT-sources"
  rm -rf "$work"; mkdir -p "$work/$name"
  local d
  local srcs=("$LINUX_DIR")
  [[ $TARGET == pinephone ]] && srcs+=("$ATF_DIR" "$UBOOT_DIR")
  has_profile cuda && srcs+=("$NVIDIA_DIR")
  for d in "${srcs[@]}"; do
    echo "  archiving $(basename "$d")"
    git -C "$d" archive --format=tar --prefix="$(basename "$d")/" HEAD \
      | gzip -1 > "$work/$name/$(basename "$d").tar.gz"
  done
  cp "$KBUILD/.config" "$work/$name/kernel.config"
  cp "$m" "$work/$name/"
  tar -C "$ROOT" -czf "$work/$name/miletos-build.tar.gz" \
    --exclude=./build --exclude=./out --exclude=./linux \
    --exclude=./u-boot --exclude=./arm-trusted-firmware --exclude=./nvidia-open --exclude=./keys .
  cat > "$work/$name/README" <<EOF
Corresponding source for the $OS_NAME ($OS_ID) $TARGET image.

- linux / u-boot / arm-trusted-firmware: exact source trees used (see manifest)
- kernel.config: kernel configuration used
- miletos-build.tar.gz: build scripts, your apps (src/) and overlay
- NVIDIA (cuda edition only): the kernel modules' source is included above;
  the user-space driver and CUDA libraries are NVIDIA's proprietary software
  under NVIDIA's own licences - check them before you give the image to others.
- Debian packages: source for every package listed in the manifest is
  available from https://snapshot.debian.org/ (by name and version), or
  with 'apt-get source <package>=<version>' on a Debian system.
EOF
  tar -C "$work" -cf "$OUT/$name.tar" "$name"
  rm -rf "$work"
  log "Done: $OUT/$name.tar"
}

# --------------------------------------------------------------------------
# WSL package (PC userland only; WSL always runs Microsoft's own kernel)
# --------------------------------------------------------------------------

step_wsl() {
  [[ $TARGET == pc ]] || die "WSL runs x86_64 only: use './prep.sh -t pc wsl'"
  [[ -d "$ROOTFS/etc" ]] || die "missing root filesystem; run './prep.sh -t pc' first"
  if has_profile cuda; then
    die "no WSL package with the cuda edition: WSL brings its own CUDA through the Windows
NVIDIA driver, and a Linux NVIDIA driver inside WSL breaks it. Build without cuda for WSL."
  fi
  local wname="miletos${VARIANT#pc}"   # miletos, miletos-research, ...
  log "Building out/$wname.wsl"
  local W="$BUILD/wsl-rootfs"
  safe_rm "$W"
  sudo cp -a "$ROOTFS" "$W"

  # WSL supplies the kernel, disks, networking and DNS.
  sudo rm -rf "$W/usr/lib/modules"
  echo '# root and mounts are managed by WSL' | sudo tee "$W/etc/fstab" >/dev/null
  sudo systemctl --root="$W" disable systemd-networkd systemd-resolved >/dev/null 2>&1 || true
  sudo rm -f "$W/etc/resolv.conf"

  sudo tee "$W/etc/wsl.conf" >/dev/null <<'EOF'
[boot]
systemd = true

[network]
hostname = miletos
generateResolvConf = true
EOF
  sudo tee "$W/etc/wsl-distribution.conf" >/dev/null <<'EOF'
[oobe]
defaultName = WSLNAME

[shortcut]
enabled = true
icon = /usr/lib/wsl/miletos.ico
EOF
  sudo sed -i "s/WSLNAME/$wname/" "$W/etc/wsl-distribution.conf"
  if [[ -f "$ROOT/wsl/miletos.ico" ]]; then
    sudo install -D -m 644 "$ROOT/wsl/miletos.ico" "$W/usr/lib/wsl/miletos.ico"
  else
    sudo sed -i '/^icon = /d' "$W/etc/wsl-distribution.conf"
  fi

  mkdir -p "$OUT"
  sudo tar --numeric-owner --xattrs -C "$W" -czf "$OUT/$wname.wsl" .
  sudo chown "$(id -u):$(id -g)" "$OUT/$wname.wsl"
  safe_rm "$W"
  log "Done: $OUT/$wname.wsl ($(du -h "$OUT/$wname.wsl" | cut -f1))"
  echo "  In Windows: double-click it, or run  wsl --install --from-file $wname.wsl"
}

# --------------------------------------------------------------------------
# Test, flash, clean
# --------------------------------------------------------------------------

step_run() {
  [[ $TARGET == pc ]] || die "'run' only works with -t pc (QEMU has no PinePhone model)"
  [[ -f "$IMG" ]] || die "no image; build it first with './prep.sh -t pc'"
  local ovmf="" f
  for f in /usr/share/ovmf/OVMF.fd /usr/share/qemu/OVMF.fd; do
    [[ -f $f ]] && { ovmf=$f; break; }
  done
  [[ -n "$ovmf" ]] || die "OVMF firmware not found; run './prep.sh deps'"
  local accel=()
  [[ -w /dev/kvm ]] && accel=(-enable-kvm -cpu host)
  echo "Starting QEMU (serial console here; quit with Ctrl-A then X)"
  qemu-system-x86_64 "${accel[@]}" -m 2G -smp 2 -bios "$ovmf" \
    -drive file="$IMG",format=raw,if=virtio \
    -nic user,model=virtio-net-pci -nographic
}

step_flash() {
  local dev="${1:-}"
  [[ -n "$dev" ]] || die "usage: ./prep.sh -t $TARGET flash /dev/sdX"
  [[ -b "$dev" ]] || die "$dev is not a block device (in WSL, attach the reader with usbipd first,
or copy $IMG to Windows and use balenaEtcher/Rufus)"
  [[ -f "$IMG" ]] || die "no image at $IMG; build it first"
  lsblk "$dev"
  read -r -p "This ERASES everything on $dev. Type the device path to confirm: " ans
  [[ "$ans" == "$dev" ]] || die "aborted"
  sudo umount "${dev}"?* 2>/dev/null || true
  sudo dd if="$IMG" of="$dev" bs=4M status=progress conv=fsync
  sync
  log "Written $IMG to $dev"
}

step_clean() {
  log "Removing build outputs (sources and keys/ kept)"
  safe_rm "$ROOT/build"
  rm -rf "$OUT"
  if [[ -d "$ATF_DIR" ]];   then make -C "$ATF_DIR" distclean || true; fi
  if [[ -d "$UBOOT_DIR" ]]; then make -C "$UBOOT_DIR" distclean || true; fi
  if [[ -d "$NVIDIA_DIR" ]]; then make -C "$NVIDIA_DIR" clean >/dev/null 2>&1 || true; fi
}

step_all() {
  if need_deps; then step_deps; fi
  step_fetch
  if [[ $TARGET == pinephone ]]; then step_atf; step_uboot; fi
  step_kernel
  step_rootfs
  step_apps
  step_overlay
  step_image
}

main() {
  while [[ $# -gt 0 && $1 == -* ]]; do
    case "$1" in
      -t|--target) [[ $# -ge 2 ]] || die "-t needs a value"; TARGET="$2"; shift 2 ;;
      -h|--help)   usage ;;
      *) die "unknown option $1" ;;
    esac
  done
  set_target
  check_env
  mkdir -p "$BUILD" "$(dirname "$KBUILD")"
  local st
  for st in "$ROOT"/build/toolroot/.thalix-stamp "$ROOT"/build/*/sysroot/.thalix-stamp; do
    if [[ -f "$st" ]]; then sudo mv "$st" "${st%/*}/.miletos-stamp"; fi
  done
  [[ $# -gt 0 ]] || set -- all
  if [[ "$1" == flash ]]; then step_flash "${2:-}"; return; fi
  local s
  for s in "$@"; do
    case "$s" in
      deps|fetch|atf|uboot|kernel|rootfs|sysroot|apps|overlay|image|all|run|sources|wsl|clean) "step_$s" ;;
      *) die "unknown step '$s' (deps fetch atf uboot kernel rootfs sysroot apps overlay image all run sources wsl clean | flash /dev/sdX)" ;;
    esac
  done
}

# Copy models named in AI_MODELS into the image, downloading them once into
# build/models and checking each against its edition's models.lock (SHA-256,
# recorded on first download).
bake_models() {
  [[ -n "$AI_MODELS" ]] || return 0
  local cat lock name repo file cache="$ROOT/build/models" first=""
  cat="$(profile_files models.txt | head -1)"
  [[ -n "$cat" ]] || die "AI_MODELS needs an edition with a model catalogue (PROFILE=ai)"
  lock="$(dirname "$cat")/models.lock"
  mkdir -p "$cache"
  sudo mkdir -p "$ROOTFS/var/lib/miletos/models"
  for name in ${AI_MODELS//,/ }; do
    read -r repo file < <(awk -v n="$name" '$1==n {print $2, $3}' "$cat") || true
    [[ -n "${file:-}" ]] || die "model '$name' is not in $cat"
    log "Model $name ($file)"
    if [[ ! -f "$cache/$file" ]]; then
      curl -fL --retry 3 -C - -o "$cache/$file.part" "https://huggingface.co/$repo/resolve/main/$file"
      mv "$cache/$file.part" "$cache/$file"
    fi
    local sum known
    sum="$(sha256sum "$cache/$file" | cut -d' ' -f1)"
    known="$(awk -v f="$file" '$2==f {print $1}' "$lock" | head -1)"
    if [[ -n "$known" && "$known" != "$sum" ]]; then
      die "SHA-256 mismatch for $file (lock: $known, file: $sum); delete build/models/$file to re-download"
    fi
    if [[ -z "$known" ]]; then echo "$sum  $file" >> "$lock"; echo "  recorded SHA-256 in ${lock#"$ROOT"/}"; fi
    sudo cp "$cache/$file" "$ROOTFS/var/lib/miletos/models/$file"
    sudo chmod 644 "$ROOTFS/var/lib/miletos/models/$file"
    [[ -n "$first" ]] || first="$file"
  done
  sudo cp "$lock" "$ROOTFS/etc/miletos/models.lock"
  # Point the server at a baked model unless its configured model is baked too.
  local conf="$ROOTFS/etc/miletos/llm.conf" cur
  cur="$(sed -n 's/^MODEL=//p' "$conf" 2>/dev/null)"
  if [[ -f "$conf" && ! -f "$ROOTFS/var/lib/miletos/models/$cur" ]]; then
    sudo sed -i "s|^MODEL=.*|MODEL=$first|" "$conf"
  fi
}

main "$@"
