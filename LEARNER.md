# Learner manual: understanding and maintaining this VM cell

This manual teaches the fundamentals of the system in this folder. Read it once
from top to bottom, then use it as a reference. No prior virtualization
experience is assumed.

The goal of the system is simple: **run an untrusted or experimental program in
a small, disposable virtual machine on an external drive, with no background
services on the host and only one folder shared with the guest.**

---

## 1. The mental model

Think of the folder as a **cell**:

- It is self-contained. Copy the folder to another drive and it still works.
- It has one disk image (`Scripts/*-guest.qcow2`) — the VM's hard drive.
- It has one shared directory (`workspace/`) — the only bridge to the host.
- It has one launcher (`Scripts/start-vm.sh`) — the only thing that starts the VM.
- It has one configuration file (`Scripts/vm.conf`) — the only place settings live.
- It has direct console access — a serial terminal, plus a GTK window for virtual consoles (TTYs) or a desktop.

There is **no management daemon**. When the launcher exits, nothing remains
running except possibly a stale per-VM socket file (`Scripts/.virtiofsd-<VM_LABEL>.sock`),
which the launcher cleans up on the next start.

### Vocabulary

| Term | Meaning here |
|---|---|
| Host | Your real computer, running the launcher. |
| Guest | The Linux system inside the virtual machine. |
| QEMU | The program that emulates/virtualizes the machine. |
| KVM | Hardware acceleration; gives the VM near-native CPU speed. |
| qcow2 | A virtual disk format that grows as you write to it (sparse). |
| virtiofs | A fast way to share a host folder with the guest. |
| Tag | The name the guest uses to mount the shared folder (`cell_share`). |
| Serial console | Text input/output over a virtual serial port, shown in your terminal. |
| GTK window | A host-side window showing the guest's VGA console. |
| Snapshot | A saved state of the disk image you can revert to. |

---

## 2. Folder tour

```
portable-console-cell/
├── Scripts/
│   ├── start-vm.sh                 # launcher (non-interactive)
│   ├── configure.sh                # one-time setup wizard -> Scripts/vm.conf
│   ├── vm.conf                     # plain-text configuration
│   ├── install-deps.sh             # host dependency check/install
│   ├── main-guest.qcow2            # created automatically (40 GB)
│   └── .virtiofsd-main.sock        # temporary per-VM socket; removed on exit
├── profiles/                       # example configs
│   ├── default.conf
│   ├── terminal-app.conf
│   ├── desktop-app.conf
│   └── throwaway.conf
├── ISO/
│   └── debian-13-netinst.iso       # you download this (not included)
├── README.md                       # usage manual
├── LEARNER.md                      # this learning and maintenance guide
├── TESTING.md                      # verification checklist
├── workspace/                      # the ONLY folder shared with the guest
├── installer/                      # extracted kernel/initrd for --cli-install
└── QEMU-GTK-CHEAT-SHEET.md         # GTK shortcuts, scrollback map, 2-terminal test checklist
```

Rule of thumb: **never edit `Scripts/start-vm.sh` for everyday changes**. Edit
`Scripts/vm.conf` or copy a profile.

---

## 3. How settings are resolved

The launcher reads settings in this order, with later ones winning:

```
defaults inside Scripts/start-vm.sh
        ↓
Scripts/vm.conf
        ↓
profiles/<name>.conf   (only when you pass --profile NAME)
        ↓
command-line flags
```

Example: `Scripts/vm.conf` says `RAM="4G"`, `--profile throwaway` sets
`RAM="3G"` and `DISK_SIZE="20G"`, and you add `--gui`. The result is 3 GB RAM,
a 20 GB disk (`Scripts/throwaway-guest.qcow2`), and a GTK window.

Key settings:

| Key | Meaning |
|---|---|
| `VM_LABEL` | Short name (`[a-zA-Z0-9_-]+`); derives disk `Scripts/<VM_LABEL>-guest.qcow2` and socket `Scripts/.virtiofsd-<VM_LABEL>.sock`. |
| `RAM` | Guest memory, e.g. `3G`, `4G`. |
| `CPUS` | Virtual CPU count. |
| `DISK_SIZE` | Size when a **new** disk is created. Does not resize an existing disk. |
| `DEFAULT_DISPLAY_MODE` | `headless` or `gui`. |
| `DEFAULT_OFFLINE` | `1` means no network by default. |
| `DEFAULT_EPHEMERAL` | `1` means discard guest disk changes on exit. |
| `DEFAULT_RO_SHARE` | `1` makes the shared folder read-only by default (same as passing `--ro-share`; default `0` = read-write; asked by `configure.sh`). |
| `INSTALLER_CACHE_DIRNAME` | Project-root subfolder used to cache the extracted installer kernel/initrd (default `installer`). |
| `ISO_KERNEL_PATH` / `ISO_INITRD_PATH` | Override installer paths for unusual ISOs (e.g. Arch `arch/boot/x86_64/vmlinuz-linux` + `arch/boot/x86_64/initramfs-linux.img`; Fedora Everything `images/pxeboot/vmlinuz` + `images/pxeboot/initrd.img`). |
| `ISO_APPEND` | Kernel parameters. The part after `---` is copied into the installed system. |

The VirtioFS tag is deliberately **fixed at `cell_share`** inside `Scripts/start-vm.sh`.
It is not a setting. This is intentional: every guest uses the same fstab line,
so cloning a VM never requires editing the guest.

---

## 4. First-time setup, step by step

All host commands below assume your current directory is the root
`portable-console-cell/` folder.

### Step A — prepare the host

```bash
sudo apt update
sudo apt install -y qemu-system-x86 qemu-utils virtiofsd libarchive-tools
sudo usermod -aG kvm "$USER"
```

Log out and back in. Verify `/dev/kvm` is readable and writable. Run:

```bash
./Scripts/install-deps.sh
```

This checks for `qemu-system-x86_64`, `qemu-img`, `virtiofsd`, and `bsdtar`.
On Debian/LMDE, `bsdtar` comes from `libarchive-tools`.

### Step B — choose settings

Either run `./Scripts/configure.sh` and answer the questions (including the
offline, ephemeral, and read-only-share isolation defaults), or edit
`Scripts/vm.conf` directly. For a first VM, the defaults are fine.

### Step C — install the guest OS

Download a Debian 13 netinst ISO into the `ISO/` folder, then:

```bash
./Scripts/start-vm.sh --cli-install --iso ./ISO/debian-13-netinst.iso
```

What happens internally:

1. A sparse 40 GB qcow2 file (`Scripts/main-guest.qcow2`) is created if absent.
2. `virtiofsd` starts with a per-VM Unix socket (`Scripts/.virtiofsd-main.sock`).
3. The script extracts the installer kernel and initrd from the ISO into `installer/`.
4. QEMU boots that kernel with `console=ttyS0,115200 text`.
5. Because `ISO_APPEND` contains `--- console=ttyS0,115200n8`, the installed
   system will also get the serial setting in its GRUB configuration.

Walk through the Debian installer. Do not install a desktop environment for a
terminal-only VM. Leave the root password blank so your user gets `sudo`.

### Step D — the critical handoff

When the installer finishes, **do not reboot from inside the installer**.
Quit QEMU:

```
Ctrl+A, then X
```

Then boot the installed system:

```bash
./Scripts/start-vm.sh
```

If you leave `--iso` in the command, you boot the installer again.
> **Arch Linux note:** `--cli-install` boots the archiso live environment on serial. Log in as `root` with an empty password and run `archinstall` normally; the launcher automatically arms a serial-console post-install hook, so no extra config file or workspace mount is needed. Choose GRUB in `archinstall` and create your user. When finished, quit with Ctrl+A, X, then boot without `--iso` and log in as your created user. If you install Arch manually instead of using `archinstall`, add the serial GRUB settings and enable `serial-getty@ttyS0.service` inside `arch-chroot /mnt` yourself (see README Part 8).

### Step E — guest setup

Inside the guest:

```bash
sudo mkdir -p /mnt/workspace
echo 'cell_share /mnt/workspace virtiofs defaults,nofail 0 0' | sudo tee -a /etc/fstab
sudo mount -a && echo MOUNT_OK
```

Verify with `mount | grep virtiofs`. Then install and configure your program,
and take a baseline snapshot (Part 6 below).

The tag must be exactly `cell_share` — underscore, not hyphen. `cell-share`
will produce `virtio-fs: tag <cell-share> not found`. `nofail` means a bad mount
warns instead of breaking `local-fs.target`, but the mount still will not work.
If `mount -a` fails, fix it before rebooting.

### When the fix itself fails: emergency mode

If a wrong fstab line **without `nofail`** survives a reboot, systemd tries to
mount it before `local-fs.target`. A missing tag makes `mnt-workspace.mount`
fail and drops the guest into emergency mode. (With `nofail`, the same failure
is only a warning.) If you left the root password blank, `sulogin`
reports `Cannot open access to console, the root account is locked`, so the
normal recovery shell does not open. Pressing Enter only continues the boot and
repeats the failure.

Three ways to repair it, and what each one is doing:

1. **Offline edit from the host** — with the VM shut down, `virt-customize`
   opens the qcow2 and edits `/etc/fstab` directly. Nothing inside the guest
   needs to run:
   ```bash
   sudo apt install libguestfs-tools
   sudo virt-customize -a Scripts/<VM_LABEL>-guest.qcow2      --edit '/etc/fstab:s/cell-share/cell_share/'
   ```
2. **GRUB `init=/bin/bash`** — this boots the kernel straight into a root shell
   before systemd processes fstab. You remount `/` read/write, fix the line,
   and reboot:
   ```bash
   mount -o remount,rw /
   sed -i 's/cell-share/cell_share/' /etc/fstab
   sync
   reboot -f
   ```
   To get there: GRUB → press `e` → append `init=/bin/bash` to the `linux`
   line → `Ctrl+X`.
3. **One-boot mask** — `systemd.mask=mnt-workspace.mount` on the `linux` line
   tells systemd to skip that mount unit once. The guest boots normally, you
   log in as your user, fix fstab, then run `sudo mount -a`.

In all three cases the real fix is the same: make the tag exactly `cell_share`.
The methods differ only in how you reach `/etc/fstab` to change it.

---

## 5. Daily use loop

1. Plug in the external drive.
2. `cd` into the `portable-console-cell/` folder.
3. `./Scripts/start-vm.sh` for headless terminal access, or `--gui` for a window.
   > **Tip (Multiple terminals without SSH or `tmux`):** If you installed via `--cli-install` without a desktop environment, launching with `--gui` opens **two** usable console interfaces at once: your launching terminal stays attached to the serial console, while the GTK window opens a direct CLI session (`tty1`). Inside the GTK window, press **Alt + Left/Right Arrow** to switch between virtual consoles `tty1` through `tty6`.
   > See QEMU-GTK-CHEAT-SHEET.md for the full GTK shortcut map and 2nd-window test checklist.
4. Work inside `/mnt/workspace`.
5. Quit with `Ctrl+A, X`.
6. If something went wrong, revert to the baseline snapshot.

Each VM label gets its own disk and socket (`Scripts/<VM_LABEL>-guest.qcow2` and
`Scripts/.virtiofsd-<VM_LABEL>.sock`). Never run two instances of the same
`VM_LABEL` simultaneously; `start-vm.sh` checks `fuser` on the socket and exits
if that VM label is already running.

---

## 6. Snapshots and recovery

A snapshot is a saved state of the disk image.

```bash
# see existing snapshots
qemu-img snapshot -l Scripts/main-guest.qcow2

# save a clean baseline (VM must be shut down)
qemu-img snapshot -c clean-baseline Scripts/main-guest.qcow2

# revert to it
qemu-img snapshot -a clean-baseline Scripts/main-guest.qcow2
```

Important limits:

- Take snapshots only while the VM is **off**.
- Snapshots do **not** include `workspace/` — that lives on the host.
- Do not use `--ephemeral` while managing snapshots.

Recommended habit: snapshot right after a clean install and configuration,
before doing real work. Name it `clean-baseline`.

---

## 7. Isolation features

### `--offline`

Removes the virtual network card. The guest cannot reach the internet or your
LAN. Useful when the program does not need network access.

### `--ephemeral`

QEMU writes all guest disk changes to a temporary overlay that is discarded on
exit. The pre-installed system and configuration remain; new packages, changes,
and any malware vanish when you quit. Files in `workspace/` survive because
they are on the host.

### `--ro-share`

`--ro-share` adds `--readonly` to `virtiofsd`, enforcing read-only on the *host* side so even guest root cannot remount the share writable. It is opt-in; the default remains read-write.

### Combining them

```bash
./Scripts/start-vm.sh --offline --ephemeral --ro-share
```

This is the strictest mode for inspecting unfamiliar code.

### What isolation does **not** do

- Except when `--ro-share` is used, it does not prevent the program from writing to the shared folder.
- It does not stop outbound traffic when NAT is enabled.
- It does not replace careful review of repository instruction files.
- It is not a substitute for backups.

---

## 8. Security habits

- Keep credentials on the host. Approve device-code logins in a host browser.
- Never put SSH keys, password-manager data, or API keys in `workspace/`.
- Treat any token inside the guest as limited and revocable.
- Inspect repository instruction files before running a program on them.
- Keep one VM per program so a problem in one cannot spread to another.
- Use a lightweight config-rule file inside the guest to restrict dangerous
  commands and network tools, if the program supports that.
- Keep the private recovery repo free of secrets.

---

## 9. Maintaining the system

### Routine checks (monthly or after updates)

```bash
./Scripts/install-deps.sh --check
bash -n Scripts/start-vm.sh
bash -n Scripts/configure.sh
for f in Scripts/vm.conf profiles/*.conf; do bash -n "$f"; done
qemu-img snapshot -l Scripts/main-guest.qcow2
df -h .                      # external drive free space
```

### After a host OS upgrade

- Re-run `./Scripts/install-deps.sh --check`.
- Verify `/dev/kvm` read/write access.
- If the host moves `virtiofsd`, the launcher already checks common paths.

### After a guest OS upgrade

- Confirm the serial console still works.
- Confirm `cell_share` still mounts (`mount | grep virtiofs`).
- Take a new baseline snapshot.

### When a profile changes

Profiles can override `Scripts/vm.conf`. If a VM behaves unexpectedly, check:

```bash
grep -nE 'RAM|CPUS|DISK_SIZE|DEFAULT_' Scripts/vm.conf profiles/*.conf
```

### Backing up

Copy the entire folder, including `Scripts/vm.conf`, `profiles/`, scripts, docs,
and the disk image, to your private repo or another drive. The folder is
self-contained; there are no hidden host dependencies beyond installed QEMU
tools.

---

## 10. Troubleshooting method

Work from the outside in:

1. **Host tools & KVM** — `./Scripts/install-deps.sh --check` (ensures `/dev/kvm` is both readable and writable).
2. **Config** — inspect `Scripts/vm.conf` and any active profile.
3. **Launch** — run `./Scripts/start-vm.sh` and read the first log lines.
4. **Installer** — if ISO extraction fails, use `bsdtar -tf ISO/your.iso | grep -iE 'vmlinuz|initrd'`.
5. **Guest boot** — capture output: `./Scripts/start-vm.sh 2>&1 | tee boot.log`.
6. **Shared folder** — check `ls -l Scripts/.virtiofsd-<VM_LABEL>.sock` while running and the fstab
   line inside the guest. It must be exactly `cell_share` with `nofail`; verify
   with `sudo mount -a && echo MOUNT_OK`.
7. **Network** — `--offline` removes the NIC; NAT otherwise allows outbound only.
8. **Recovery** — revert the baseline snapshot, or use the fstab repair methods
   in Step E if the guest cannot boot.

Common symptoms:

| Symptom | Likely cause |
|---|---|
| "tool missing" although installed | Binary in `/usr/libexec`; launcher detects it automatically |
| `/dev/kvm is not accessible` | User lacks read/write access to `/dev/kvm`; run `sudo usermod -aG kvm "$USER"` and re-login |
| `bsdtar` package not found | Use `libarchive-tools` on Debian/LMDE |
| No kernel/initrd found | ISO layout differs; check with `bsdtar -tf` |
| GRUB then silence after "Loading initial ramdisk" | Installed kernel lacks `console=ttyS0`; see README Part 2.1 |
| Installer repeats after completion | You rebooted with `--iso` still attached |
| `Another VM (...) is already using ...` | That `VM_LABEL` is already running; shut it down first |
| `virtio-fs: tag <...> not found` | fstab tag typo; must be `cell_share` with an underscore |
| `Failed to mount mnt-workspace.mount` / emergency mode | Wrong fstab tag **and no `nofail`** in the fstab line; with `nofail`, the same failure is only a warning |
| Recovery mode says root account locked | No root password set; use offline edit or GRUB `init=/bin/bash` |
| `sudo` not working | User not in `sudo` group; use one of the fstab/root repair methods above |

---

## 11. Exercises

1. Change `RAM` in `Scripts/vm.conf` from `4G` to `3G`; boot once and observe.
2. Clone the folder, rename it, install an OS with `--profile throwaway --iso ./ISO/debian-13-netinst.iso --cli-install`, and confirm the disk filename is `Scripts/throwaway-guest.qcow2`.
3. Create a file in `workspace/` on the host and read it in the guest at `/mnt/workspace`.
4. Boot with `--offline` and confirm no network device exists in the guest.
5. Boot with `--ephemeral`, create a file in the guest home, quit, restart, and confirm the file is gone but a file in `workspace/` remains.
6. Take a snapshot, make a change, revert, and verify the change disappeared.
7. Break `ISO_KERNEL_PATH` deliberately on a test ISO, read the error, and fix it using the paths printed by the launcher.
8. Restore the whole folder from your private repo to a new drive and boot it.
9. Launch a CLI-only VM with --gui, log in on the serial console, then switch to the GTK window and use Alt + Right Arrow to log into tty2.
    
---

## 12. Quick glossary

- **Sparse file** — a file that reports a large size but only uses blocks you write.
- **Passthrough** — the guest sees the host UID/GID for the shared folder.
- **memfd** — shared memory used by virtiofsd; required for VirtioFS.
- **NAT** — guest can initiate outbound connections; unsolicited inbound connections are not forwarded. The guest can reach host services through the user-mode gateway at `10.0.2.2:<port>`.
- **Overlay/snapshot** — temporary copy-on-write layer for disk changes.
- **Device-code login** — you approve a code in a browser on the host instead of entering a password in the guest.
- **Baseline** — a known-good snapshot you can always return to.

---

## 13. Final principles

1. Keep it small: no desktop, no daemon, no SSH.
2. Keep it portable: everything relative to the folder.
3. Keep it readable: plain-text config, documented flags.
4. Keep it recoverable: baseline snapshots and a private copy of these files.
5. Keep it isolated: one program per VM, one shared folder, credentials on host.

When in doubt, read `Scripts/start-vm.sh` — it is the actual definition of the system.
