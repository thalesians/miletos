#!/usr/bin/env bash
# release.sh - package ΜΙΛΗΤΟΣ builds from out/ for a GitHub release.
#
#   ./release.sh TAG              prepare release/TAG/ (compress, split, checksums, sign)
#   ./release.sh TAG --publish    ...then create the GitHub release with gh
#
# What it does:
#   - compresses each out/miletos-*.img with xz (balenaEtcher, Rufus and
#     Raspberry Pi Imager read .img.xz directly)
#   - adds the .wsl packages, manifests and GPL source bundles
#   - refuses anything that may not be redistributed (cuda editions contain
#     NVIDIA's proprietary software)
#   - splits files over GitHub's 2 GiB asset limit into numbered parts
#   - writes SHA256SUMS and signs it twice: ML-DSA-65 (post-quantum) and
#     Ed25519; the public keys go to release-keys/ (commit them)
#   - writes NOTES.md with download and verification instructions
#
# Signing keys are created on first use in keys/ (private - never commit or
# share; back them up) and reused, so users can verify every release with the
# same public keys.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$ROOT/out"
KEYS="$ROOT/keys"
PUBKEYS="$ROOT/release-keys"
TOOLROOT="$ROOT/build/toolroot"
SPLIT_AT=$(( ${SPLIT_MB:-1900} * 1024 * 1024 ))   # stay safely under GitHub's 2 GiB per file

die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
log() { printf '\n==> %s\n' "$*"; }

TAG="${1:-}"
PUBLISH="${2:-}"
[[ -n "$TAG" && "$TAG" != -* ]] || die "usage: ./release.sh TAG [--publish]   (e.g. v2026.12.0)"
[[ "$TAG" =~ ^[A-Za-z0-9._-]+$ ]] || die "TAG may only contain letters, digits, . _ -"
[[ -z "$PUBLISH" || "$PUBLISH" == --publish ]] || die "unknown option $PUBLISH"
REL="$ROOT/release/$TAG"

shopt -s nullglob
imgs=("$OUT"/miletos-*.img)
wsls=("$OUT"/*.wsl)
(( ${#imgs[@]} + ${#wsls[@]} > 0 )) || die "nothing in out/ - build images first"
for f in "${imgs[@]}" "${wsls[@]}"; do
  case "$(basename "$f")" in
    *cuda*) die "$(basename "$f") contains NVIDIA's proprietary driver; don't publish it (move it out of out/)" ;;
  esac
done
mkdir -p "$REL"

# ---- 1. images (xz), WSL packages, manifests, sources
log "Collecting files into release/$TAG"
for f in "${imgs[@]}"; do
  b="$(basename "$f")"
  if [[ -f "$REL/$b.xz" && "$REL/$b.xz" -nt "$f" ]] || [[ -f "$REL/$b.xz.part00" && "$REL/$b.xz.part00" -nt "$f" ]]; then
    echo "  $b.xz up to date"
  else
    echo "  compressing $b ($(du -h --apparent-size "$f" | cut -f1))..."
    xz -T0 -6 -c "$f" > "$REL/$b.xz.tmp" && mv "$REL/$b.xz.tmp" "$REL/$b.xz"
  fi
  m="${f%.img}.manifest"
  [[ -f "$m" ]] && cp "$m" "$REL/"
  s="${f%.img}-sources.tar"
  if [[ -f "$s" ]]; then cp "$s" "$REL/"; else echo "  WARNING: no $(basename "$s") - run ./prep.sh sources for this image (GPL)"; fi
done
for f in "${wsls[@]}"; do cp "$f" "$REL/"; done

# ---- 2. split anything too big for GitHub (keeping the whole file's checksum)
joined="$REL/.joined.sha256"
touch "$joined"
for f in "$REL"/*; do
  [[ -f "$f" && "$f" != *.part[0-9][0-9] ]] || continue
  if (( $(stat -c %s "$f") > SPLIT_AT )); then
    b="$(basename "$f")"
    echo "  splitting $b (over $((SPLIT_AT / 1024 / 1024)) MiB per file)"
    grep -v "  $b\$" "$joined" > "$joined.tmp" || true
    (cd "$REL" && sha256sum "$b") >> "$joined.tmp"
    mv "$joined.tmp" "$joined"
    rm -f -- "$f".part[0-9][0-9]
    split -b "$SPLIT_AT" -d -a 2 "$f" "$f.part"
    rm -f -- "${f:?}"
  fi
done

# ---- 3. checksums
log "Checksums"
( cd "$REL" && rm -f SHA256SUMS SHA256SUMS.* && \
  { find . -maxdepth 1 -type f ! -name '.*' ! -name 'NOTES.md' ! -name '*.pem' ! -name 'SHA256SUMS*' \
      -printf '%f\n' | sort | xargs -d '\n' sha256sum
    cat .joined.sha256      # whole files that were split into parts
  } > .SHA256SUMS.tmp && mv .SHA256SUMS.tmp SHA256SUMS )
sed 's/^/  /' "$REL/SHA256SUMS"

# ---- 4. signatures: ML-DSA-65 (post-quantum) + Ed25519
log "Signing SHA256SUMS"
mkdir -p "$KEYS" "$PUBKEYS"
chmod 700 "$KEYS"
has_mldsa() { "$@" list -signature-algorithms 2>/dev/null | grep -qi 'ml-dsa'; }

# Ed25519 - any OpenSSL 1.1.1+
ed="$KEYS/release-ed25519.pem"
if [[ ! -f "$ed" ]]; then
  (umask 077; openssl genpkey -algorithm ED25519 -out "$ed")
  echo "  created $ed (private - back it up)"
fi
openssl pkey -in "$ed" -pubout -out "$PUBKEYS/release-ed25519.pub.pem"
openssl pkeyutl -sign -rawin -inkey "$ed" -in "$REL/SHA256SUMS" -out "$REL/SHA256SUMS.ed25519.sig"

# ML-DSA-65 - needs OpenSSL 3.5+: the host's, or the Debian tool root's
ml="$KEYS/release-mldsa65.pem"
mldsa() { # openssl arguments (file paths under $ROOT or /tmp)
  if has_mldsa openssl; then openssl "$@"; return; fi
  [[ -x "$TOOLROOT/usr/bin/openssl" ]] && has_mldsa sudo chroot "$TOOLROOT" /usr/bin/openssl \
    || die "no OpenSSL with ML-DSA here (needs 3.5+); build a kernel once (it creates the tool root), or set ALLOW_CLASSICAL=1"
  local w="$TOOLROOT/tmp/miletos-sign" a args=()
  sudo rm -rf -- "${w:?}"; sudo mkdir -p "$w"
  for a in "$@"; do
    if [[ -f "$a" ]]; then sudo cp "$a" "$w/"; args+=("/tmp/miletos-sign/$(basename "$a")")
    elif [[ "$a" == "$ROOT"/* || "$a" == "$KEYS"/* ]]; then args+=("/tmp/miletos-sign/$(basename "$a")")
    else args+=("$a"); fi
  done
  sudo chroot "$TOOLROOT" /usr/bin/openssl "${args[@]}"
  for a in "$@"; do   # copy outputs back
    if [[ "$a" == "$ROOT"/* && -f "$w/$(basename "$a")" && ! -f "$a" ]]; then
      # shellcheck disable=SC2024  # written as you, on purpose
      sudo cat "$w/$(basename "$a")" > "$a"
    fi
  done
  sudo rm -rf -- "${w:?}"                      # never leave the private key behind
}
if [[ "${ALLOW_CLASSICAL:-0}" == 1 ]] && ! has_mldsa openssl && [[ ! -x "$TOOLROOT/usr/bin/openssl" ]]; then
  echo "  WARNING: ALLOW_CLASSICAL=1 - Ed25519 only, no post-quantum signature"
else
  if [[ ! -f "$ml" ]]; then
    (umask 077; mldsa genpkey -algorithm ML-DSA-65 -out "$ml")
    chmod 600 "$ml"
    echo "  created $ml (private - back it up)"
  fi
  rm -f "$PUBKEYS/release-mldsa65.pub.pem"
  mldsa pkey -in "$ml" -pubout -out "$PUBKEYS/release-mldsa65.pub.pem"
  rm -f "$REL/SHA256SUMS.mldsa65.sig"
  mldsa pkeyutl -sign -rawin -inkey "$ml" -in "$REL/SHA256SUMS" -out "$REL/SHA256SUMS.mldsa65.sig"
fi
cp "$PUBKEYS"/*.pub.pem "$REL/"
ls -1 "$REL"/SHA256SUMS* | sed 's|.*/|  |'

# ---- 5. release notes
log "Release notes"
{
  echo "# ΜΙΛΗΤΟΣ $TAG"
  echo
  echo "Debian 13 based Linux for Intel/AMD PCs, WSL and the PinePhone, built by \`prep.sh\`"
  echo "from pinned sources. Each image has a \`.manifest\` listing every component and version."
  echo
  echo "## Files"
  echo
  echo '| File | Size |'
  echo '|---|---|'
  for f in "$REL"/*; do
    b="$(basename "$f")"; [[ "$b" == NOTES.md ]] && continue
    echo "| \`$b\` | $(du -h "$f" | cut -f1) |"
  done
  echo
  echo "## Install"
  echo
  echo "- **PC:** write \`miletos-pc*.img.xz\` to a USB stick with balenaEtcher or Rufus, boot in UEFI mode (Secure Boot off)."
  echo "- **WSL:** double-click a \`.wsl\` file, or \`wsl --install --from-file miletos.wsl\`."
  echo "- **PinePhone:** write \`miletos-pinephone.img.xz\` to an SD card."
  echo "- Log in as \`root\` with password \`miletos\`; you must choose a new password at first login."
  echo
  if compgen -G "$REL/*.part[0-9][0-9]" >/dev/null; then
    echo "Files ending in \`.part00\`, \`.part01\`, ... are one file split for GitHub; join them first:"
    echo "\`cat FILE.part* > FILE\` (Linux/WSL) or \`copy /b FILE.part00+FILE.part01 FILE\` (Windows)."
    echo
  fi
  echo "## Verify"
  echo
  echo '```sh'
  echo 'sha256sum -c SHA256SUMS --ignore-missing'
  echo '# Ed25519 (OpenSSL 1.1.1+):'
  echo 'openssl pkeyutl -verify -rawin -pubin -inkey release-ed25519.pub.pem -in SHA256SUMS -sigfile SHA256SUMS.ed25519.sig'
  if [[ -f "$REL/SHA256SUMS.mldsa65.sig" ]]; then
    echo '# ML-DSA-65, post-quantum (OpenSSL 3.5+):'
    echo 'openssl pkeyutl -verify -rawin -pubin -inkey release-mldsa65.pub.pem -in SHA256SUMS -sigfile SHA256SUMS.mldsa65.sig'
  fi
  echo '```'
  echo
  echo "Compare the public keys with the ones in the repository's \`release-keys/\` folder."
  echo
  echo "## Source"
  echo
  echo "The \`-sources.tar\` files hold the corresponding source (kernel, boot loader, build"
  echo "scripts); Debian packages' source is at snapshot.debian.org by the versions in each manifest."
} > "$REL/NOTES.md"
echo "  release/$TAG/NOTES.md"
du -sh "$REL" | sed 's/^/  total: /'

# ---- 6. publish
if [[ "$PUBLISH" == --publish ]]; then
  command -v gh >/dev/null || die "install the GitHub CLI first: sudo apt install gh && gh auth login"
  log "Publishing $TAG on GitHub"
  assets=()
  for f in "$REL"/*; do [[ "$(basename "$f")" == NOTES.md ]] || assets+=("$f"); done
  gh release create "$TAG" "${assets[@]}" --title "ΜΙΛΗΤΟΣ $TAG" --notes-file "$REL/NOTES.md"
else
  echo
  echo "Check release/$TAG, then publish with:  ./release.sh $TAG --publish"
fi
