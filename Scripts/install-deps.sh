#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# install-deps.sh -- check (and optionally install) the host tools needed by
# start-vm.sh.
#
# The one dependency that matters specifically for `--cli-install` is bsdtar:
# it reads the Debian ISO directly, so the script does NOT need to fall back to
# `sudo mount -o loop,ro` when extracting install.amd64/vmlinuz and
# install.amd64/initrd.gz.
#
# Usage:
#   ./install-deps.sh              # check all, install anything missing
#   ./install-deps.sh --check      # report only, change nothing
#   ./install-deps.sh --bsdtar-only # check/install only bsdtar (cli-install)
# ---------------------------------------------------------------------------
set -Eeuo pipefail

CHECK_ONLY=0
BSDTAR_ONLY=0
for arg in "$@"; do
    case "$arg" in
        --check) CHECK_ONLY=1 ;;
        --bsdtar-only) BSDTAR_ONLY=1 ;;
        -h|--help)
            cat <<EOF
Usage: $0 [--check] [--bsdtar-only]

  --check        Only report what is present/missing; do not install.
  --bsdtar-only  Only check/install bsdtar (from package libarchive-tools on
                 Debian/LMDE); needed for --cli-install without sudo.
EOF
            exit 0 ;;
        *) echo "Unknown option: $arg" >&2; exit 1 ;;
    esac
done

log() { printf '\n[install-deps] %s\n' "$*"; }

# Debian/LMDE often installs virtiofsd in /usr/libexec, which is not in PATH.
find_command() {
    local name="$1" path
    if command -v "$name" >/dev/null 2>&1; then
        command -v "$name"
        return 0
    fi
    for path in \
        "/usr/libexec/${name}" \
        "/usr/lib/${name}" \
        "/usr/local/bin/${name}" \
        "/usr/bin/${name}"; do
        if [ -x "$path" ]; then
            printf '%s\n' "$path"
            return 0
        fi
    done
    return 1
}

command -v apt-get >/dev/null 2>&1 || {
    echo "This script expects a Debian/Ubuntu-style host with apt." >&2
    echo "Install manually: qemu-system-x86 qemu-utils virtiofsd libarchive-tools" >&2
    exit 1
}

# command -> package pairs
if [ "$BSDTAR_ONLY" -eq 1 ]; then
    COMMANDS=(bsdtar)
    PACKAGES=(libarchive-tools)
else
    COMMANDS=(qemu-system-x86_64 qemu-img virtiofsd bsdtar)
    PACKAGES=(qemu-system-x86 qemu-utils virtiofsd libarchive-tools)
fi

MISSING_COMMANDS=()
MISSING_PACKAGES=()
log "Checking host tools"
for i in "${!COMMANDS[@]}"; do
    cmd="${COMMANDS[$i]}"
    pkg="${PACKAGES[$i]}"
    resolved="$(find_command "$cmd" || true)"
    if [ -n "$resolved" ]; then
        printf '  OK       %-22s (%s)\n' "$cmd" "$resolved"
    else
        printf '  MISSING  %-22s -> package: %s\n' "$cmd" "$pkg"
        MISSING_COMMANDS+=("$cmd")
        MISSING_PACKAGES+=("$pkg")
    fi
done

if [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
    log "KVM device available: /dev/kvm"
else
    log "WARNING: /dev/kvm is not readable by this user."
    echo "         Add yourself to the kvm group and re-login:"
    echo "         sudo usermod -aG kvm \"\$USER\""
fi

if [ "${#MISSING_PACKAGES[@]}" -eq 0 ]; then
    log "All required tools are present. Nothing to install."
    if [ "$BSDTAR_ONLY" -eq 1 ]; then
        echo "  --cli-install can now extract the ISO without sudo mount."
    fi
    exit 0
fi

if [ "$CHECK_ONLY" -eq 1 ]; then
    log "Check-only mode: not installing. Missing packages: ${MISSING_PACKAGES[*]}"
    exit 0
fi

if [ "$(id -u)" -ne 0 ] && ! command -v sudo >/dev/null 2>&1; then
    echo "Need root or sudo to install packages. Run as root or install sudo." >&2
    exit 1
fi

SUDO=""
[ "$(id -u)" -ne 0 ] && SUDO="sudo"

log "Installing: ${MISSING_PACKAGES[*]}"
$SUDO apt-get update
# shellcheck disable=SC2086
$SUDO apt-get install -y "${MISSING_PACKAGES[@]}"

log "Rechecking"
still_missing=0
for cmd in "${MISSING_COMMANDS[@]}"; do
    resolved="$(find_command "$cmd" || true)"
    if [ -n "$resolved" ]; then
        printf '  OK       %s (%s)\n' "$cmd" "$resolved"
    else
        printf '  FAILED   %s\n' "$cmd"
        still_missing=1
    fi
done

if [ "$still_missing" -eq 0 ]; then
    log "Done. --cli-install will use bsdtar, not 'sudo mount -o loop,ro'."
else
    log "Some tools still missing; check the apt output above."
    exit 1
fi
