#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# configure.sh -- one-time, safe setup wizard.
#
# Asks a handful of questions and writes vm.conf, which start-vm.sh sources.
# It deliberately does NOT ask for API keys, passwords, account details, or
# low-level QEMU internals. Nothing is asked on every daily launch.
#
# Usage: ./configure.sh
# ---------------------------------------------------------------------------
set -Eeuo pipefail

BASE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$BASE_DIR/vm.conf"

# Prefill from an existing config, if any.
if [ -f "$CONFIG_FILE" ]; then
    # shellcheck disable=SC1090
    . "$CONFIG_FILE"
fi
VM_LABEL="${VM_LABEL:-main}"
RAM="${RAM:-3G}"
CPUS="${CPUS:-2}"
DISK_SIZE="${DISK_SIZE:-40G}"
ISO_KERNEL_PATH="${ISO_KERNEL_PATH:-}"
ISO_INITRD_PATH="${ISO_INITRD_PATH:-}"
ISO_APPEND="${ISO_APPEND:-console=ttyS0,115200 text --- console=ttyS0,115200n8}"
DEFAULT_DISPLAY_MODE="${DEFAULT_DISPLAY_MODE:-headless}"
DEFAULT_OFFLINE="${DEFAULT_OFFLINE:-0}"
DEFAULT_EPHEMERAL="${DEFAULT_EPHEMERAL:-0}"
DEFAULT_RO_SHARE="${DEFAULT_RO_SHARE:-0}"

ask() {
    local prompt="$1" default="${2:-}" answer=""
    if [ -n "$default" ]; then
        read -r -p "$prompt [$default]: " answer || true
        printf '%s' "${answer:-$default}"
    else
        read -r -p "$prompt: " answer || true
        printf '%s' "$answer"
    fi
}

yesno() {
    local answer
    answer="$(ask "$1" "${2:-N}")"
    case "$answer" in [Yy]*) return 0 ;; *) return 1 ;; esac
}

# Quote a value so it is safe to write as a shell assignment.
q() {
    local s="$1"
    s="${s//$'\n'/ }"
    s="${s//$'\r'/}"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//\$/\\\$}"
    s="${s//\`/\\\`}"
    printf '"%s"' "$s"
}

echo "This writes $CONFIG_FILE (no secrets are requested)."

if [ -f "$CONFIG_FILE" ]; then
    BACKUP="${CONFIG_FILE}.bak.$(date +%Y%m%d-%H%M%S)"
    cp -p "$CONFIG_FILE" "$BACKUP"
    echo "Existing config backed up to: $BACKUP"
    if ! yesno "Overwrite vm.conf with the answers below?" "Y"; then
        echo "Nothing changed."
        exit 0
    fi
fi

echo
echo "--- VM identity and hardware ---"
while true; do
    VM_LABEL="$(ask "Tool / purpose name (letters, numbers, -, _)" "$VM_LABEL")"
    if [[ "$VM_LABEL" =~ ^[a-zA-Z0-9_-]+$ ]]; then break; fi
    echo "Invalid name. Use only letters, numbers, hyphen and underscore."
done

RAM="$(ask "RAM (e.g. 3G, 4G)" "$RAM")"
CPUS="$(ask "vCPUs" "$CPUS")"
DISK_SIZE="$(ask "Disk size for a NEW disk (e.g. 40G)" "$DISK_SIZE")"

echo
echo "--- Interface and sharing ---"
GTYPE="$(ask "Guest type: 1 = headless CLI program, 2 = GUI desktop app (1/2)" \
    "$([ "$DEFAULT_DISPLAY_MODE" = gui ] && echo 2 || echo 1)")"
if [ "$GTYPE" = "2" ]; then
    DEFAULT_DISPLAY_MODE="gui"
else
    DEFAULT_DISPLAY_MODE="headless"
fi

echo
echo "Note: the VirtioFS tag is a constant (cell_share). No tag question is needed;"
echo "every guest uses the same fstab line: cell_share /mnt/workspace virtiofs defaults,nofail 0 0"

echo
echo "--- ISO / installer (only used with --iso) ---"
if yesno "Let start-vm.sh auto-detect the ISO kernel/initrd (Debian, Mint/LMDE, Arch, Fedora)?" "Y"; then
    ISO_KERNEL_PATH=""
    ISO_INITRD_PATH=""
else
    ISO_KERNEL_PATH="$(ask "Kernel path inside ISO (e.g. install.amd64/vmlinuz)" "$ISO_KERNEL_PATH")"
    ISO_INITRD_PATH="$(ask "Initrd path inside ISO (e.g. install.amd64/initrd.gz)" "$ISO_INITRD_PATH")"
fi
ISO_APPEND="$(ask "Kernel append line" "$ISO_APPEND")"

echo
echo "--- Isolation defaults (can still be overridden per run) ---"
if yesno "Default to --offline (no virtual NIC)?" "N"; then DEFAULT_OFFLINE=1; else DEFAULT_OFFLINE=0; fi
if yesno "Default to --ephemeral (discard guest disk changes)?" "N"; then DEFAULT_EPHEMERAL=1; else DEFAULT_EPHEMERAL=0; fi
if yesno "Default to --ro-share (read-only shared folder)?" "N"; then DEFAULT_RO_SHARE=1; else DEFAULT_RO_SHARE=0; fi

cat > "$CONFIG_FILE" <<EOF
# vm.conf -- written by configure.sh on $(date +%Y-%m-%d).
# Sourced by start-vm.sh. Never put secrets in this file.

# Identity: disk becomes ${VM_LABEL}-guest.qcow2
VM_LABEL=$(q "$VM_LABEL")

# Hardware
RAM=$(q "$RAM")
CPUS=$(q "$CPUS")
DISK_SIZE=$(q "$DISK_SIZE")

# VirtioFS tag is a constant in start-vm.sh: cell_share.
# Every guest fstab uses: cell_share /mnt/workspace virtiofs defaults,nofail 0 0
INSTALLER_CACHE_DIRNAME="installer"

# --cli-install ISO layout (empty = auto-detect)
ISO_KERNEL_PATH=$(q "$ISO_KERNEL_PATH")
ISO_INITRD_PATH=$(q "$ISO_INITRD_PATH")
ISO_APPEND=$(q "$ISO_APPEND")

# Daily-run defaults
DEFAULT_DISPLAY_MODE=$(q "$DEFAULT_DISPLAY_MODE")
DEFAULT_OFFLINE=${DEFAULT_OFFLINE}
DEFAULT_EPHEMERAL=${DEFAULT_EPHEMERAL}
DEFAULT_RO_SHARE=${DEFAULT_RO_SHARE}
EOF

echo
echo "Wrote $CONFIG_FILE"
echo
echo "Next steps:"
echo "  1. ./Scripts/install-deps.sh            # host tools (bsdtar avoids sudo ISO mount)"
echo "  2. ./Scripts/start-vm.sh --iso ./ISO/<iso>.iso --cli-install   # OR --gui-install"
echo "  3. In the guest: enable serial console, then in /etc/fstab write exactly:"
echo "       cell_share /mnt/workspace virtiofs defaults,nofail 0 0"
echo "     then: sudo mkdir -p /mnt/workspace && sudo mount -a"
echo "  4. Daily: ./Scripts/start-vm.sh         # or: ./Scripts/start-vm.sh --profile <name>"
echo
echo "Tip: you can also start from a prepared example:"
echo "  cp profiles/desktop-app.conf Scripts/vm.conf"
