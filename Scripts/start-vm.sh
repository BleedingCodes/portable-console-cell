#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# start-vm.sh -- pure QEMU/KVM launcher for the isolated terminal program VM.
#
# No libvirt, no libvirtd, no background daemons. Everything lives in the
# folder where this script sits (intended to be an external drive):
#
# portable-console-cell/
# ├──Scripts/
# │   ├── start-vm.sh            # launcher (non-interactive)
# |   ├── configure.sh           # one-time setup wizard -> vm.conf
# │   ├── vm.conf                # plain-text configuration
# │   ├── install-deps.sh        # host dependency check/install
# │   ├── main-guest.qcow2       # created automatically (40 GB)
# │   └── .virtiofsd.sock        # temporary; removed on exit
# ├── profiles/                  # example configs
# │   ├── default.conf
# │   ├── terminal-app.conf
# │   ├── desktop-app.conf
# │   └── throwaway.conf
# ├── ISO/
# │   └──debian-13-netinst.iso   # you download this (not included)
# ├── README.md                  # this manual
# ├── LEARNER.md                 # learning and maintenance guide
# ├── TESTING.md                 # verification checklist
# ├── workspace/                 # the ONLY folder shared with the guest
# └── installer/                # extracted kernel/initrd for --cli-install
#
# Typical use:
#   ./start-vm.sh --iso ./debian-13-netinst.iso --gui-install   # install OS (GUI)
#   ./start-vm.sh --iso ./debian-13-netinst.iso --cli-install   # install OS (serial)
#   ./start-vm.sh                                              # daily, headless
#   ./start-vm.sh --gui                                        # daily, GTK window
#   ./start-vm.sh --offline --ephemeral                        # air-gapped throwaway
#
# See README.md for the full walkthrough and manual guest setup.
# ---------------------------------------------------------------------------
set -Eeuo pipefail

# Built-in defaults. These are overridden, in order, by:
#   1. vm.conf              (in this folder)
#   2. --profile NAME       (profiles/NAME.conf)
#   3. command-line flags
# See vm.conf and profiles/ for the supported keys.
VM_LABEL="main"
RAM="3G"
CPUS="2"
DISK_SIZE="40G"
# NOTE: SHARE_TAG is deliberately NOT configurable here. It is set to the
# constant "cell_share" after config/profile loading (see below).
INSTALLER_CACHE_DIRNAME="installer"
ISO_KERNEL_PATH=""
ISO_INITRD_PATH=""
# Params before "---" are for the installer; after "---" are copied into the
# installed system's GRUB config by Debian's installer. Keep console in both.
DEFAULT_ISO_APPEND="console=ttyS0,115200 text --- console=ttyS0,115200n8"
ISO_APPEND="$DEFAULT_ISO_APPEND"
DEFAULT_DISPLAY_MODE="headless"
DEFAULT_OFFLINE=0
DEFAULT_EPHEMERAL=0
DEFAULT_RO_SHARE=0
RO_SHARE=""

BASE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# User config: plain KEY=VALUE shell file (written by configure.sh).
CONFIG_FILE="$BASE_DIR/vm.conf"
if [ -f "$CONFIG_FILE" ]; then
    # shellcheck disable=SC1090
    . "$CONFIG_FILE"
fi

# ----------------------------- helpers -------------------------------------
log() { printf '\n[start-vm] %s\n' "$*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

# Debian/LMDE often installs virtiofsd in /usr/libexec, which is NOT in PATH.
# Resolve commands by name OR by their common absolute locations.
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

usage() {
    cat <<EOF
Usage: $0 [options]

Options:
  --iso PATH        Attach an installer ISO (first-time OS installation).
  --gui-install     With --iso: boot the graphical Debian installer (GTK window).
  --cli-install     With --iso: boot the text installer over serial console.
                    (Extracts the installer kernel/initrd from the ISO automatically.)
  --headless        Daily mode: no GUI, serial console on this terminal (default).
  --gui             Daily mode: GTK window, plus serial console on this terminal.
  --offline         Remove the virtual NIC (-nic none): full air-gap.
  --ephemeral       Throwaway session (-snapshot): guest disk changes are
                    discarded on exit; files in workspace/ still persist.
  --ro-share        Export workspace/ read-only to the guest (virtiofsd --readonly).
                    Guest can read /mnt/workspace but cannot write to it.
  --profile NAME    Load profiles/NAME.conf, overriding vm.conf.
  -h, --help        Show this help.

Install mode wins over daily display mode when --iso is used.
Leave a serial session with Ctrl+A then X (QEMU monitor 'quit').
EOF
}

# ----------------------------- arguments -----------------------------------
ISO_PATH=""
ISO_MODE=""
PROFILE_NAME=""
DISPLAY_MODE=""     # resolved after optional profile is loaded
OFFLINE=""
EPHEMERAL=""
ISO_MOUNT_DIR=""
EXTRACT_DIR=""
VIRTIOFSD_PID=""
ARCH_SETUP_FILE=""

while [ $# -gt 0 ]; do
    case "$1" in
        --iso)        [ $# -ge 2 ] || die "--iso requires a path"; ISO_PATH="$2"; shift 2 ;;
        --gui-install)   ISO_MODE="gui"; shift ;;
        --cli-install)   ISO_MODE="cli"; shift ;;
        --headless)   DISPLAY_MODE="headless"; shift ;;
        --gui)        DISPLAY_MODE="gui"; shift ;;
        --offline)    OFFLINE=1; shift ;;
        --ephemeral)  EPHEMERAL=1; shift ;;
        --profile)    [ $# -ge 2 ] || die "--profile requires a name"; PROFILE_NAME="$2"; shift 2 ;;
        --ro-share)   RO_SHARE=1; shift ;;
        -h|--help)    usage; exit 0 ;;
        *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
    esac
done

# A named profile overrides vm.conf. Explicit command-line flags still win.
if [ -n "$PROFILE_NAME" ]; then
    if ! [[ "$PROFILE_NAME" =~ ^[a-zA-Z0-9_-]+$ ]]; then
        die "Invalid profile name: $PROFILE_NAME"
    fi
    PROFILE_FILE="$BASE_DIR/../profiles/${PROFILE_NAME}.conf"
    [ -f "$PROFILE_FILE" ] || die "Profile not found: $PROFILE_FILE"
    # shellcheck disable=SC1090
    . "$PROFILE_FILE"
    log "Loaded profile: ${PROFILE_NAME}"
fi

if [ -z "$DISPLAY_MODE" ]; then DISPLAY_MODE="${DEFAULT_DISPLAY_MODE:-headless}"; fi
if [ -z "$OFFLINE" ]; then OFFLINE="${DEFAULT_OFFLINE:-0}"; fi
if [ -z "$EPHEMERAL" ]; then EPHEMERAL="${DEFAULT_EPHEMERAL:-0}"; fi
if [ -z "$RO_SHARE" ]; then RO_SHARE="${DEFAULT_RO_SHARE:-0}"; fi

# Constant VirtioFS tag. Set AFTER config/profile sourcing so no stale
# SHARE_TAG line can override it. Every guest fstab uses the same tag:
#   cell_share /mnt/workspace virtiofs defaults,nofail 0 0
SHARE_TAG="cell_share"

# Validate VM_LABEL to prevent path traversal from manual edits or profiles.
[[ "$VM_LABEL" =~ ^[a-zA-Z0-9_-]+$ ]] || die "Invalid VM_LABEL: $VM_LABEL"

# Derive per-VM paths from VM_LABEL (terminal program by default).
DISK_IMG="$BASE_DIR/${VM_LABEL}-guest.qcow2"
SHARED_DIR="$BASE_DIR/../workspace"
SOCK_PATH="$BASE_DIR/.virtiofsd-${VM_LABEL}.sock"
INSTALLER_DIR="$BASE_DIR/../$INSTALLER_CACHE_DIRNAME"

if [ -n "$ISO_PATH" ] && [ ! -f "$ISO_PATH" ]; then die "ISO not found: $ISO_PATH"; fi
if [ -n "$ISO_MODE" ] && [ -z "$ISO_PATH" ]; then die "Installer mode needs --iso PATH"; fi
if [ -z "$ISO_MODE" ]; then ISO_MODE="gui"; fi   # default installer interface

# ----------------------------- pre-flight ----------------------------------
for pair in \
    "qemu-system-x86_64:qemu-system-x86" \
    "qemu-img:qemu-utils" \
    "virtiofsd:virtiofsd"; do
    cmd="${pair%%:*}"
    pkg="${pair##*:}"
    resolved="$(find_command "$cmd" || true)"
    if [ -z "$resolved" ]; then
        echo "ERROR: command '$cmd' not found. It is provided by package '$pkg'." >&2
        echo "  PATH=$PATH" >&2
        echo "  Note: Debian/LMDE puts virtiofsd at /usr/libexec/virtiofsd; this launcher detects that." >&2
        die "Install or reinstall with: sudo apt install --reinstall $pkg"
    fi
    log "Found $cmd -> $resolved"
done
[ -r /dev/kvm ] && [ -w /dev/kvm ] || die "/dev/kvm is not accessible; add your user to the kvm group and re-login (sudo usermod -aG kvm \"\$USER\")."
mkdir -p "$SHARED_DIR" "$INSTALLER_DIR"
if [ -S "$SOCK_PATH" ]; then
    if command -v fuser >/dev/null 2>&1 && fuser "$SOCK_PATH" >/dev/null 2>&1; then
        die "Another VM (${VM_LABEL}) is already using $SOCK_PATH — shut it down first."
    fi
    log "Removing stale VirtioFS socket: $SOCK_PATH"
    rm -f "$SOCK_PATH"
fi


# Single EXIT cleanup: stop virtiofsd, remove its socket, unmount a temporarily
# loop-mounted ISO (only used when bsdtar is unavailable).
cleanup() {
    if [ -n "${VIRTIOFSD_PID:-}" ] && kill -0 "$VIRTIOFSD_PID" 2>/dev/null; then
        kill "$VIRTIOFSD_PID" 2>/dev/null || true
        wait "$VIRTIOFSD_PID" 2>/dev/null || true
    fi
    rm -f "$SOCK_PATH"
    if [ -n "$EXTRACT_DIR" ]; then rm -rf "$EXTRACT_DIR"; fi
    if [ -n "${ARCH_SETUP_FILE:-}" ]; then rm -f "$ARCH_SETUP_FILE"; fi
    if [ -n "$ISO_MOUNT_DIR" ] && [ -d "$ISO_MOUNT_DIR" ]; then
        sudo umount "$ISO_MOUNT_DIR" 2>/dev/null || true
        sudo rmdir "$ISO_MOUNT_DIR" 2>/dev/null || true
    fi
}
trap cleanup EXIT

if [ ! -f "$DISK_IMG" ]; then
    log "Creating new VM disk (${DISK_SIZE}) at $DISK_IMG"
    qemu-img create -f qcow2 "$DISK_IMG" "$DISK_SIZE"
fi

VIRTIOFSD_BIN="$(find_command virtiofsd)"
[ -n "$VIRTIOFSD_BIN" ] && [ -x "$VIRTIOFSD_BIN" ] || die "virtiofsd not found in PATH or /usr/libexec."
log "Using virtiofsd: $VIRTIOFSD_BIN"

# ------------------ extract installer kernel/initrd if needed --------------
KERNEL_ARGS=()
CDROM_ARGS=()
BOOT_ARGS=()
FW_CFG_ARGS=()
if [ -n "$ISO_PATH" ]; then
    CDROM_ARGS=(-cdrom "$ISO_PATH")
    if [ "$ISO_MODE" = "gui" ]; then
        BOOT_ARGS=(-boot d)
        log "Installer interface: GUI (GTK window) - works with any bootable ISO"
    else
        log "Installer interface: CLI (serial console)"
        if ! command -v bsdtar >/dev/null 2>&1; then
            log "NOTE: bsdtar is missing, so ISO extraction will use 'sudo mount -o loop,ro'."
            log "      Run './install-deps.sh --bsdtar-only' to avoid that sudo step."
        fi

        VMLINUZ="$INSTALLER_DIR/vmlinuz"
        INITRD="$INSTALLER_DIR/initrd.gz"
        EXTRACT_DIR="$INSTALLER_DIR/extract"
        rm -f "$VMLINUZ" "$INITRD"
        rm -rf "$EXTRACT_DIR"
        mkdir -p "$EXTRACT_DIR"

        # Known kernel/initrd layouts. Override with ISO_KERNEL_PATH/ISO_INITRD_PATH.
        CANDIDATES=(
            "install.amd/vmlinuz:install.amd/initrd.gz"           # Debian 13 (trixie)
            "install.amd64/vmlinuz:install.amd64/initrd.gz"       # Debian 12 and older
            "install/vmlinuz:install/initrd.gz"                   # Ubuntu / some Mint ISOs
            "casper/vmlinuz:casper/initrd.lz"                     # Linux Mint / Ubuntu live ISOs (.lz)
            "casper/vmlinuz:casper/initrd"                        # Ubuntu / Mint live ISOs
            "live/vmlinuz:live/initrd.lz"                         # LMDE / Debian live ISOs (.lz)
            "live/vmlinuz:live/initrd.img"                        # Debian live ISOs (.img)
            "arch/boot/x86_64/vmlinuz-linux:arch/boot/x86_64/initramfs-linux.img"   # Arch (archiso live ISO)
            "images/pxeboot/vmlinuz:images/pxeboot/initrd.img"    # Fedora Everything/netinst (Anaconda pxeboot)
        )
        if [ -n "$ISO_KERNEL_PATH" ] || [ -n "$ISO_INITRD_PATH" ]; then
            CANDIDATES=("${ISO_KERNEL_PATH}:${ISO_INITRD_PATH}")
        fi

        HAVE_BSDTAR=0
        if command -v bsdtar >/dev/null 2>&1; then HAVE_BSDTAR=1; fi
        if [ "$HAVE_BSDTAR" -eq 1 ]; then
            log "ISO extraction method: bsdtar"
        else
            log "ISO extraction method: sudo loop-mount (bsdtar not found)"
        fi
        if [ "$HAVE_BSDTAR" -eq 0 ]; then
            ISO_MOUNT_DIR="/mnt/portable-cell-iso-$$"
            sudo mkdir -p "$ISO_MOUNT_DIR"
            sudo mount -o loop,ro "$ISO_PATH" "$ISO_MOUNT_DIR"
        fi

        FOUND_LAYOUT=""
        for pair in "${CANDIDATES[@]}"; do
            k="${pair%%:*}"
            i="${pair##*:}"
            if [ -z "$k" ] || [ -z "$i" ]; then continue; fi
            ok=0
            if [ "$HAVE_BSDTAR" -eq 1 ]; then
                # bsdtar preserves the ISO directory structure: extract into a
                # temporary tree, then copy to the flat names QEMU needs.
                if bsdtar -xf "$ISO_PATH" -C "$EXTRACT_DIR" "$k" "$i" 2>/dev/null; then
                    if [ -f "$EXTRACT_DIR/$k" ] && [ -f "$EXTRACT_DIR/$i" ]; then
                        cp "$EXTRACT_DIR/$k" "$VMLINUZ"
                        cp "$EXTRACT_DIR/$i" "$INITRD"
                        ok=1
                    fi
                fi
            else
                if [ -f "$ISO_MOUNT_DIR/$k" ] && [ -f "$ISO_MOUNT_DIR/$i" ]; then
                    cp "$ISO_MOUNT_DIR/$k" "$VMLINUZ"
                    cp "$ISO_MOUNT_DIR/$i" "$INITRD"
                    ok=1
                fi
            fi
            if [ "$ok" -eq 1 ]; then
                FOUND_LAYOUT="$k"
                log "Found ISO layout: $k + $i"
                break
            fi
            rm -f "$VMLINUZ" "$INITRD"
            rm -rf "$EXTRACT_DIR"
            mkdir -p "$EXTRACT_DIR"
        done

        rm -rf "$EXTRACT_DIR"
        EXTRACT_DIR=""

        if [ "$HAVE_BSDTAR" -eq 0 ]; then
            sudo umount "$ISO_MOUNT_DIR" 2>/dev/null || true
            sudo rmdir "$ISO_MOUNT_DIR" 2>/dev/null || true
            ISO_MOUNT_DIR=""
        fi

        if [ ! -f "$VMLINUZ" ] || [ ! -f "$INITRD" ]; then
            printf '%s\n' "ERROR: no known kernel/initrd layout found in this ISO." >&2
            printf '%s\n' "  Set ISO_KERNEL_PATH and ISO_INITRD_PATH in vm.conf (README Part 8)." >&2
            printf '%s\n' '  Debian 13 example: ISO_KERNEL_PATH="install.amd/vmlinuz"' >&2
            printf '%s\n' '                     ISO_INITRD_PATH="install.amd/initrd.gz"' >&2
            printf '%s\n' '  Debian 12 example: ISO_KERNEL_PATH="install.amd64/vmlinuz"' >&2
            printf '%s\n' '                     ISO_INITRD_PATH="install.amd64/initrd.gz"' >&2
            printf '%s\n' '  Arch example: ISO_KERNEL_PATH="arch/boot/x86_64/vmlinuz-linux"' >&2
            printf '%s\n' '               ISO_INITRD_PATH="arch/boot/x86_64/initramfs-linux.img"' >&2
            printf '%s\n' '  Fedora Everything example: ISO_KERNEL_PATH="images/pxeboot/vmlinuz"' >&2
            printf '%s\n' '                             ISO_INITRD_PATH="images/pxeboot/initrd.img"' >&2
            if [ "$HAVE_BSDTAR" -eq 1 ]; then
                ISO_HITS="$(bsdtar -tf "$ISO_PATH" 2>/dev/null | grep -iE 'vmlinuz|initrd|initramfs' | head -20 || true)"
                if [ -n "$ISO_HITS" ]; then
                    printf '%s\n' "  Matching entries actually present in this ISO:" >&2
                    printf '%s\n' "$ISO_HITS" >&2
                else
                    printf '%s\n' "  bsdtar listed no vmlinuz/initrd entries — check the file is a real ISO:" >&2
                    printf '%s\n' "    file '$ISO_PATH'" >&2
                    printf '%s\n' "    bsdtar -tf '$ISO_PATH' | head" >&2
                fi
            else
                printf '%s\n' "  bsdtar is not installed; install it with: sudo apt install libarchive-tools" >&2
            fi
            die "See the paths above and set them in vm.conf."
        fi
        # Live desktop ISOs (Mint casper, LMDE/Debian live) require boot=casper or
        # boot=live to mount their squashfs root filesystem when booted directly.
        # Casper also requires username=mint (otherwise no live user is created).
        if [ "$ISO_APPEND" = "$DEFAULT_ISO_APPEND" ]; then
            case "$FOUND_LAYOUT" in
                casper/*)
                    ISO_APPEND="boot=casper username=mint hostname=mint console=ttyS0,115200"
                    log "Auto-detected casper live ISO: using ISO_APPEND=\"$ISO_APPEND\""
                    log "NOTE: Desktop live ISOs have no CLI installer (use --gui-install to install; live login is 'mint' with blank password)."
                    ;;
                live/*)
                    ISO_APPEND="boot=live components console=ttyS0,115200"
                    log "Auto-detected live-boot ISO: using ISO_APPEND=\"$ISO_APPEND\""
                    log "NOTE: Desktop live ISOs have no CLI installer (use --gui-install to install; live login is 'mint' with blank password)."
                    ;;
                arch/*)
                    ISO_APPEND="archisobasedir=arch archisodevice=/dev/sr0 console=ttyS0,115200"
                    ARCH_SETUP_FILE="$(mktemp "${TMPDIR:-/tmp}/portable-cell-arch-setup.XXXXXX.sh")"
                    cat > "$ARCH_SETUP_FILE" <<'ARCH_SETUP'
#!/bin/sh
set -eu
cat > /etc/archinstall-cell.json <<'JSON'
{
  "custom_commands": [
    "if [ -f /etc/default/grub ]; then sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT=\"/&console=tty0 console=ttyS0,115200 /' /etc/default/grub; printf '%s\\n' 'GRUB_TERMINAL_INPUT=\"console serial\"' 'GRUB_TERMINAL_OUTPUT=\"console serial\"' 'GRUB_SERIAL_COMMAND=\"serial --unit=0 --speed=115200\"' >> /etc/default/grub; grub-mkconfig -o /boot/grub/grub.cfg; fi",
    "systemctl enable serial-getty@ttyS0.service"
  ]
}
JSON
if [ -e /usr/bin/archinstall ] && [ ! -e /usr/bin/archinstall.orig ]; then
    mv /usr/bin/archinstall /usr/bin/archinstall.orig
    cat > /usr/bin/archinstall <<'WRAPPER'
#!/bin/sh
for arg in "$@"; do
    case "$arg" in
        --config|--config=*|--config-url|--config-url=*)
            exec /usr/bin/archinstall.orig "$@"
            ;;
    esac
done
exec /usr/bin/archinstall.orig --config /etc/archinstall-cell.json "$@"
WRAPPER
    chmod 0755 /usr/bin/archinstall
fi
printf '\n[cell] Arch serial-console hook armed; run archinstall as usual.\n' > /dev/ttyS0 2>/dev/null || true
ARCH_SETUP
                    ISO_APPEND="$ISO_APPEND script=/sys/firmware/qemu_fw_cfg/by_name/opt/cell/arch-setup/raw"
                    FW_CFG_ARGS=(-fw_cfg "name=opt/cell/arch-setup,file=$ARCH_SETUP_FILE")
                    log "Auto-detected Arch ISO: serial append + automatic archinstall post-install hook"
                    log "NOTE: Arch ISO boots the live environment on serial; log in as 'root' (blank password), then run 'archinstall' as usual."
                    ;;
                images/pxeboot/*)
                    ISO_APPEND="inst.text console=ttyS0,115200n8"
                    log "Auto-detected Fedora/Anaconda pxeboot ISO: using ISO_APPEND=\"$ISO_APPEND\""
                    log "NOTE: If this is a Fedora Workstation Live ISO, it has no serial CLI installer — use --gui-install instead."
                    ;;
            esac
        fi

        KERNEL_ARGS=(-kernel "$VMLINUZ" -initrd "$INITRD" -append "$ISO_APPEND")
    fi
fi

# ------------------ display / console selection ----------------------------
if [ -n "$ISO_PATH" ] && [ "$ISO_MODE" = "gui" ]; then
    DISPLAY_MODE="gui"
elif [ -n "$ISO_PATH" ] && [ "$ISO_MODE" = "cli" ]; then
    DISPLAY_MODE="headless"
fi

if [ "$DISPLAY_MODE" = "gui" ]; then
    DISPLAY_ARGS=(-display gtk -serial mon:stdio)
    log "Interface: GTK window (serial console also available in this terminal)"
else
    DISPLAY_ARGS=(-display none -serial mon:stdio)
    log "Interface: headless serial console (Ctrl+A then X to quit QEMU)"
fi

PORT_ARGS=(-parallel none)

# ------------------ network / ephemeral switches ---------------------------
NET_ARGS=(-nic user,model=virtio-net-pci)
if [ "$OFFLINE" -eq 1 ]; then
    NET_ARGS=(-nic none)
    log "OFFLINE: no virtual NIC"
fi
EPHEMERAL_ARGS=()
if [ "$EPHEMERAL" -eq 1 ]; then
    EPHEMERAL_ARGS=(-snapshot)
    log "EPHEMERAL: guest disk changes discarded on exit"
fi

# ------------------ virtiofsd (manual, no daemon) --------------------------
log "Starting virtiofsd, sharing ONLY: $SHARED_DIR (tag: $SHARE_TAG)"
VIRTIOFSD_ARGS=(
    "--socket-path=$SOCK_PATH"
    "--shared-dir=$SHARED_DIR"
    "--cache=auto"
    "--sandbox=namespace"
)
if [ "$RO_SHARE" -eq 1 ]; then
    VIRTIOFSD_ARGS+=(--readonly)
    log "RO-SHARE: workspace/ exported read-only (guest writes will fail)"
fi
"$VIRTIOFSD_BIN" "${VIRTIOFSD_ARGS[@]}" &
VIRTIOFSD_PID=$!
for _ in $(seq 1 30); do
    [ -S "$SOCK_PATH" ] && break
    kill -0 "$VIRTIOFSD_PID" 2>/dev/null || die "virtiofsd exited unexpectedly before creating $SOCK_PATH"
    sleep 0.1
done

[ -S "$SOCK_PATH" ] || die "virtiofsd socket did not appear at $SOCK_PATH"

# ------------------ launch QEMU --------------------------------------------
log "Launching QEMU/KVM VM"
# Do NOT use `exec` here: the EXIT trap above must run after QEMU exits so
# virtiofsd is stopped and its socket is removed.
qemu-system-x86_64 \
    -enable-kvm \
    -machine q35 \
    -cpu host \
    -smp "$CPUS" \
    -m "$RAM" \
    -object "memory-backend-memfd,id=mem,size=${RAM},share=on" \
    -numa node,memdev=mem \
    -chardev "socket,id=char0,path=${SOCK_PATH}" \
    -device "vhost-user-fs-pci,queue-size=1024,chardev=char0,tag=${SHARE_TAG}" \
    -drive "file=${DISK_IMG},format=qcow2,if=virtio" \
    "${NET_ARGS[@]}" \
    "${EPHEMERAL_ARGS[@]}" \
    "${CDROM_ARGS[@]}" \
    "${BOOT_ARGS[@]}" \
    "${KERNEL_ARGS[@]}" \
    "${FW_CFG_ARGS[@]}" \
    "${PORT_ARGS[@]}" \
    "${DISPLAY_ARGS[@]}" 
    
