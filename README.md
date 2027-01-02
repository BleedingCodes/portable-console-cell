# portable-console-cell
### x86_64 Bash QEMU/KVM VM Creator

***DISCLOSURE: MADE WITH AI, TESTED BY A HUMAN(Me)***

> Tested and working on Debian/Ubuntu/Fedora/Arch via Debian 13 netinst, LMDE, Linux Mint, Fedora Workstation and Fedora Everything netinst.
>
> * openSUSE not yet tested.

This folder builds **one self-contained virtual machine** for trying a program
in isolation. The example is a terminal program, but the same pattern works for
a desktop application or a throwaway experiment.

## Supported scope (current)

- **Host:** Linux x86_64 with KVM (`/dev/kvm`); the dependency helper targets apt-based hosts.
- **Guest:** x86_64 Linux.
- **Guest firmware:** the launcher currently uses QEMU's default legacy BIOS (SeaBIOS); UEFI/OVMF is supported by QEMU/KVM but is not configured by the launcher yet.
- **Primary tested path:** LMDE.
- **Additional documented paths:** Arch (`archinstall` serial hook), Fedora Everything pxeboot, Mint/Ubuntu/LMDE live serial shell.
- **Other x86_64 Linux ISOs:** generally bootable with `--gui-install`; `--cli-install` may require manual `ISO_KERNEL_PATH` / `ISO_INITRD_PATH` / `ISO_APPEND`.
- **Not yet verified:** openSUSE, other host distros without apt, non-x86 architectures.
- **Out of scope for now:** libvirt replacement, multi-OS manager, macOS/Windows host support, other host distros without apt, and non-x86 guests.

See **LEARNER.md** for a step-by-step learning guide, and **TESTING.md** for a
verification checklist.

---

## Quick reference

Run these commands from the root `portable-console-cell/` directory:

```bash
./Scripts/install-deps.sh                                         # check/install host tools
./Scripts/configure.sh                                            # optional: answer questions -> Scripts/vm.conf
./Scripts/start-vm.sh --iso ./ISO/debian-13-netinst.iso --cli-install   # install OS (serial)
./Scripts/start-vm.sh --iso ./ISO/debian-13-netinst.iso --gui-install   # install OS (window)
./Scripts/start-vm.sh                                             # daily: headless serial console
./Scripts/start-vm.sh --gui                                       # daily: GTK window
./Scripts/start-vm.sh --offline --ephemeral                       # air-gapped throwaway session
./Scripts/start-vm.sh --gui --ro-share                            # read-only workspace inspection
sudo virsh ...                                                    # NOT USED: this project has no libvirt
```

Quit a serial session with **Ctrl+A**, then **X**.

---

## What you are creating

| Item | Default |
|---|---|
| Hypervisor | Pure QEMU/KVM (`qemu-system-x86_64`) |
| RAM | 3 GB (`RAM="3G"`, or `4G` in default `Scripts/vm.conf`) |
| vCPUs | 2 |
| Disk | 40 GB sparse `qcow2`, created automatically inside `Scripts/` |
| Disk file | `Scripts/<VM_LABEL>-guest.qcow2` → `Scripts/main-guest.qcow2` by default |
| OS install | ISO-based, with GUI or CLI installer switch |
| Guest setup | Manual — documented below |
| File sharing | `virtiofsd` started by the script, per-VM Unix socket (`Scripts/.virtiofsd-<VM_LABEL>.sock`), constant tag `cell_share`, mounted at `/mnt/workspace` |
| Snapshots | `qemu-img snapshot -c/-a clean-baseline Scripts/main-guest.qcow2` |
| Interfaces | Headless serial console and/or GTK window |
| Isolation switches | `--offline` (air-gap), `--ephemeral` (throwaway), and `--ro-share` Guest side /mnt/workspace is Read only | 
| Network | QEMU user-mode NAT, outbound only |

---

## Folder layout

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
│   └── <x86_64-Linux>.iso          # you download this (not included)
├── README.md                       # this manual
├── LEARNER.md                      # learning and maintenance guide
├── TESTING.md                      # verification checklist
├── workspace/                      # the ONLY folder shared with the guest
├── installer/                      # extracted kernel/initrd for --cli-install
└── QEMU-GTK-CHEAT-SHEET.md         # GTK shortcuts, scrollback map, 2-terminal test checklist
```

---

## Files

| File | Purpose |
|---|---|
| `Scripts/start-vm.sh` | Launches `virtiofsd` + QEMU, handles flags, cleans up on exit. |
| `Scripts/configure.sh` | Optional wizard. Asks safe questions (name, RAM, CPU, disk, interface, ISO layout, isolation defaults — offline, ephemeral, and read-only share) and writes `Scripts/vm.conf`. Never asks for secrets. The VirtioFS tag is fixed, so it is not asked. |
| `Scripts/vm.conf` | Plain KEY=VALUE config sourced by `Scripts/start-vm.sh`. |
| `profiles/` | Ready-made configs: `default`, `terminal-app`, `desktop-app`, `throwaway`. |
| `Scripts/install-deps.sh` | Checks/installs host tools. `--bsdtar-only` installs `libarchive-tools`, which provides `bsdtar` on Debian/LMDE. |
| `README.md` | Usage reference. |
| `LEARNER.md` | Fundamentals, maintenance, and exercises. |
| `TESTING.md` | Test matrix and trust checklist. |
| `QEMU-GTK-CHEAT-SHEET.md` | GTK-window shortcuts, fullscreen/grab escapes, scrollback map, and 2-terminal test checklist. |

Settings resolve in this order (**later wins**):

```
built-in defaults  ->  Scripts/vm.conf  ->  --profile NAME  ->  command-line flags
```

---

## Host prerequisites (Debian / LMDE)

```bash
sudo apt update
sudo apt install -y qemu-system-x86 qemu-utils virtiofsd libarchive-tools
sudo usermod -aG kvm "$USER"
```

Log out and back in so your user has read and write access to `/dev/kvm` without sudo.

Make the Bash scripts executable:

```bash
chmod +x ./Scripts/*.sh
```

Check tools:

```bash
./Scripts/install-deps.sh              # check all, install missing
./Scripts/install-deps.sh --check      # report only
./Scripts/install-deps.sh --bsdtar-only # just the CLI-install dependency
```

`bsdtar` comes from package **`libarchive-tools`** on Debian/LMDE. It lets the
script read the ISO directly, avoiding `sudo mount -o loop,ro`.

---

## `Scripts/start-vm.sh` options

| Option | Meaning |
|---|---|
| `--iso PATH` | Attach an installer ISO (first-time install only). |
| `--gui-install` | With `--iso`: graphical installer in a GTK window. |
| `--cli-install` | With `--iso`: text installer over the serial console. Auto-detects kernel/initrd. |
| `--headless` | Daily mode: no window, serial console in the launching terminal (default). |
| `--gui` | Daily mode: GTK window; serial console also available in the terminal. |
| `--offline` | Remove the virtual NIC (`-nic none`): full air-gap. |
| `--ephemeral` | Throwaway session (`-snapshot`): guest disk changes vanish on exit; `workspace/` still persists. |
| `--profile NAME` | Load `profiles/NAME.conf`, overriding `Scripts/vm.conf` (flags still win). |
| `--ro-share` | Export `workspace/` read-only via `virtiofsd --readonly`: guest can read `/mnt/workspace` but cannot write. Default is read-write unless `DEFAULT_RO_SHARE=1` is set in `Scripts/vm.conf` (the `configure.sh` wizard can set that default). |
| `-h`, `--help` | Show help. |

When `--iso` is used, the install mode decides the interface for that run.
If `--iso` is given without `--gui-install` or `--cli-install`, the launcher defaults to the GUI installer.

---

## Part 1 — Install the guest OS

Download a x86_64 Linux architecture ISO into the `ISO/` folder:

### Graphical installer

```bash
./Scripts/start-vm.sh --iso ./ISO/<Linux-x86_64-architecture>.iso --gui-install
```

### Text installer over serial

```bash
./Scripts/start-vm.sh --cli-install --iso ./ISO/<Linux-x86_64-architecture>.iso
```

The script extracts the installer kernel/initrd into `installer/` and boots with `console=ttyS0,115200 text`.
The default `ISO_APPEND` also includes `--- console=ttyS0,115200n8`, which tells
Debian's installer to copy the console setting into the **installed system's**
GRUB config. That is what makes the installed VM usable headlessly.

**Important handoff:** when installation completes, do **not** reboot while
`--iso` is still attached — that boots the installer again. Quit with
**Ctrl+A, X**, then run `./Scripts/start-vm.sh` with no flags.

---

## Part 2 — Guest setup (manual)

These steps happen inside the VM after the x86_64 Linux distro is installed.

### 2.1 Serial console (fallback / verification)

With the default `ISO_APPEND`, a fresh x86_64 Linux distro install should already have this.
If you see GRUB and `Loading initial ramdisk ...` followed by silence, the
installed kernel lacks the serial setting. Fix it:

```bash
sudo nano /etc/default/grub
# set: GRUB_CMDLINE_LINUX_DEFAULT="quiet console=ttyS0,115200"
sudo update-grub
sudo systemctl enable --now serial-getty@ttyS0.service
sudo reboot
```

You can also boot once with `--gui` and do this from the window, or press `e`
at GRUB, append `console=ttyS0,115200` to the `linux` line, and boot with
`Ctrl+X`.

### 2.2 Make your user a sudoer (if needed)

If you entered a root password during installation, your user may not be in
the `sudo` group. As root:

```bash
apt update && apt install -y sudo
usermod -aG sudo <your-username>
reboot
```

Log out/in or reboot, then `sudo whoami` should print `root`.

If you cannot get root because you left the root password blank, note that
Debian's recovery/rescue shell cannot open: `Cannot open access to console,
the root account is locked`. Use one of the methods in Troubleshooting —
GRUB `init=/bin/bash`, or an offline edit from the host — then run the `usermod`
command and `reboot -f`.

For a clean rebuild, leave the root password blank during installation; Debian
will add your user to `sudo` automatically.

### 2.3 Mount the shared folder

The VirtioFS tag is always **`cell_share`** — underscore, not hyphen. Tags are
case-sensitive and must match exactly.

```bash
sudo mkdir -p /mnt/workspace
echo 'cell_share /mnt/workspace virtiofs defaults,nofail 0 0' | sudo tee -a /etc/fstab
sudo mount -a && echo MOUNT_OK
mount | grep virtiofs        # should show cell_share
```

`nofail` means a missing or mistyped share produces a warning instead of
dropping the guest into emergency mode at boot. If `mount -a` reports an error,
**do not reboot** — fix the fstab line first. The tag never changes between
VMs, so cloning never requires editing fstab.

### 2.4 Install a terminal program

Use the program's official install method. Common patterns:

```bash
sudo apt install -y curl git ca-certificates build-essential
curl -fsSL <vendor-install-url> | bash
# or: npm install -g <terminal-program-package>
<program> --version
```

Authenticate using a device-code flow approved in a browser **on the host**.
Keep long-lived API keys on the host; a device-code session token in the guest
is unavoidable for CLI authentication, so treat it as limited and revocable.

### 2.5 Basic hardening

If the program supports policy/config rules, keep them in its config file under
your home directory. Typical rules:

- require approval for shell commands by default;
- allow safe read-only commands;
- deny network tools (`curl`, `wget`, `nc`, `ssh`) unless needed;
- deny destructive commands (`rm -rf *`, `git push *`);
- deny reading secrets (`**/.env*`, `**/.ssh/*`, `**/id_rsa*`);
- gate web fetching to "ask";
- restrict which providers/endpoints may be used.

Check your program's version — rule formats differ between major versions.

---

## Part 3 — Daily interfaces

```bash
./Scripts/start-vm.sh         # headless serial console (default)
./Scripts/start-vm.sh --gui   # GTK window; serial console still available in terminal
```

Both can be used at the same time. During installation, the install flag wins.

### Tip: Multiple terminals without SSH or `tmux`

If you installed via `--cli-install` without a desktop environment, launching with `--gui` gives you multiple interactive shells at once:

- **Terminal 1:** The serial console in your launching terminal.
- **Terminal 2+:** The GTK window, which opens a direct CLI session (`tty1`). Use **Alt + Left/Right Arrow** inside the GTK window to switch between virtual consoles `tty1` through `tty6`.
- **Input & clipboard isolation:** Clicking inside the GTK window captures your keyboard (press **Ctrl+Alt+G** to release input grab back to the host). Shared clipboard is intentionally disabled so an untrusted guest cannot read or inject data into your host clipboard.
- **Exiting safely from TUI apps:** Exit full-screen terminal programs (such as `opencode`, `vim`, or `htop`) before closing the QEMU GTK window via the **X** button, or shut down cleanly (`sudo poweroff` or `Ctrl+A, X`). Force-closing the GTK window kills QEMU mid-session and leaves TUI mouse-tracking codes (`35;...M`) printing in your host terminal. **This still happens when using the dual-terminal trick**, exit the terminal entirely after shutting down the VM cleanly.
- **Fullscreen & shortcuts:** **Ctrl+Alt+F** toggles QEMU fullscreen; **Ctrl+Alt+M** restores the menubar if a desktop steals `Ctrl+Alt+…`. `-parallel none` removes the unused `parallel0` tab, so the GTK window has one display tab and **Ctrl+Alt+2** does nothing — the QEMU monitor is on Terminal 1 via `Ctrl+A, c`. Debian 13's `tty1`–`tty6` have no kernel scrollback; use `tmux` there or scroll Terminal 1 with your host terminal emulator.
- **Full key map & 2nd-window test checklist:** see [QEMU GTK cheat sheet](QEMU-GTK-CHEAT-SHEET.md).

Note that `workspace/` stays read-write by default for convenience, and `--ro-share` is the opt-in server-side read-only switch for inspecting untrusted code (`DEFAULT_RO_SHARE=1` in `Scripts/vm.conf`, or answering yes in `configure.sh`, makes read-only the default).

---

## Part 4 — Isolation switches

```bash
./Scripts/start-vm.sh --offline
./Scripts/start-vm.sh --ephemeral
./Scripts/start-vm.sh --ro-share
./Scripts/start-vm.sh --offline --ephemeral --ro-share
```

- `--offline` removes the virtual NIC: no network at all.
- `--ephemeral` uses QEMU's `-snapshot`: guest disk changes are discarded on
  exit; files in `workspace/` still persist on the host.
- `--ro-share` makes /mnt/workspace read only on guest

---

## Part 5 — Snapshots

While the VM is shut down:

```bash
# List the snapshots:
qemu-img snapshot -l Scripts/main-guest.qcow2

# Create a snapshot:
qemu-img snapshot -c clean-baseline Scripts/main-guest.qcow2

# Restore/Revert to a snapshot:
qemu-img snapshot -a clean-baseline Scripts/main-guest.qcow2

# Delete a snapshot:
qemu-img snapshot -d clean-baseline Scripts/main-guest.qcow2
```

Snapshots cover the disk image, **not** the contents of `workspace/`.

---

## Part 6 — Credentials

- Never put SSH keys, GPG keys, password-manager data, browser sessions, or
  API keys in the guest or in `workspace/`.
- Approve device-code logins in a browser on the host.
- Do credential handling and pushes from the host.
- Inspect repo instruction files (for example `INSTRUCTIONS.md`, `NOTES.md`,
  `.config/`, MCP configs) before letting a program work on a repository.
- Optional: if you run a local model service on the host, the guest can reach
  the host loopback at `10.0.2.2:<port>` under user-mode networking, avoiding
  keys in the guest entirely.
- **Treat `workspace/` files as untrusted on the host:** Because `virtiofsd` maps files directly to the host filesystem, a malicious guest program cannot escape `/mnt/workspace`, *but* it can plant symlinks pointing to sensitive host paths (e.g., `~/.ssh/id_rsa`) or create executables/scripts that execute if you open or run them on your host OS later.
- **Avoid running `sudo` inside `/mnt/workspace`:** Files created as root in the guest may end up owned by your host user or carry unexpected permissions on the host filesystem.


---

## Part 7 — Reusing the pattern

One folder = one VM = one disk + one workspace + one VirtioFS tag. Clone it:

```bash
cp -a portable-console-cell my-other-vm
cd my-other-vm
rm -f Scripts/*-guest.qcow2 Scripts/.virtiofsd-*.sock
rm -rf workspace/*
cp profiles/terminal-app.conf Scripts/vm.conf   # or run ./Scripts/configure.sh
./Scripts/start-vm.sh --iso ./ISO/debian-13-netinst.iso --cli-install
```

`VM_LABEL` derives the disk name (`Scripts/<VM_LABEL>-guest.qcow2`) and socket
name (`Scripts/.virtiofsd-<VM_LABEL>.sock`). The tag stays `cell_share`, so
guest fstab never changes. Never point two VMs at one qcow2.

Profiles: `default`, `terminal-app`, `desktop-app`, `throwaway`. Use
`./Scripts/start-vm.sh --profile NAME`.

---

## Part 8 — Other Linux flavors

`--gui-install` works with any bootable ISO. `--cli-install` auto-detects:

```
install.amd/vmlinuz   + install.amd/initrd.gz       # Debian 13
install.amd64/vmlinuz + install.amd64/initrd.gz     # Debian 12 and older
install/vmlinuz       + install/initrd.gz           # Ubuntu / Mint netboot installers
casper/vmlinuz        + casper/initrd.lz            # Linux Mint / Ubuntu live ISOs
casper/vmlinuz        + casper/initrd               # Ubuntu / Mint live ISOs (alternate filename)
live/vmlinuz          + live/initrd.lz              # LMDE / Debian live ISOs
live/vmlinuz          + live/initrd.img             # Debian live ISOs (.img)
images/pxeboot/vmlinuz + images/pxeboot/initrd.img  # Fedora Everything/netinst (Anaconda)
arch/boot/x86_64/vmlinuz-linux + arch/boot/x86_64/initramfs-linux.img           # Arch (archiso live ISO)
```

Override in `Scripts/vm.conf` if needed:

```bash
ISO_KERNEL_PATH="path/inside/iso/vmlinuz"
ISO_INITRD_PATH="path/inside/iso/initrd.img"
ISO_APPEND="console=ttyS0,115200 text --- console=ttyS0,115200n8"
# Fedora Everything/netinst
ISO_KERNEL_PATH="images/pxeboot/vmlinuz"
ISO_INITRD_PATH="images/pxeboot/initrd.img"
ISO_APPEND="inst.text console=ttyS0,115200n8"
```

Inspect with `bsdtar -tf ISO/your.iso | grep -iE 'vmlinuz|initrd|initramfs'`.

### Note on Desktop Live ISOs (Linux Mint, LMDE, Ubuntu Desktop, Fedora WorkStation)

* **Use `--gui-install` for installation:** Desktop Live ISOs do **not** include a text-mode (CLI) installer—they only ship with graphical installers (Ubiquity or Calamares). To install Mint or LMDE onto the VM disk, run `--gui-install` once, complete the desktop setup, and then configure serial console output inside the guest (see **Part 2.1**) if you want to run `--headless` daily.
* **How far `--cli-install` gets:** `--cli-install` is designed for dedicated text installers. On Mint, Fedora WS or LMDE Live ISOs, it will only boot you into a **live serial shell**, not an installer:
  1. `start-vm.sh` auto-detects and supplies the required live-boot flags when `ISO_APPEND` is left at its default.    
  2. **Important login caveat:** On Linux Mint, booting with `boot=casper` alone (without `username=mint`) creates **no user account at all**, leaving you at a `login:` prompt where no username or password will work. When `username=mint` is passed (or on LMDE by default), log in at the serial `login:` prompt with username **`mint`** and an **empty password** (press Enter), then run `sudo -i` for root.
  3. From there, you have a working live root shell (useful for manual disk partitioning, `debootstrap`, or rescue tasks), **but you cannot launch the Mint/LMDE installer** without a graphical display.
* **Fedora Everything (netinst):** uses Anaconda pxeboot (`images/pxeboot/vmlinuz` + `images/pxeboot/initrd.img`). It can be installed via `--cli-install` (serial/text) after the pxeboot layout is auto-detected or manually overridden; use `inst.text console=ttyS0,115200n8` for a clean serial text installer. Fedora Workstation is a Live GUI ISO — use `--gui-install` for that.
* **Arch Linux (archiso live ISO):** `--cli-install` boots the live Arch environment on the serial console and automatically arms the repo's serial-console post-install hook for `archinstall` (no extra files or mounts). Arch ISOs need `archisobasedir=arch` plus a medium locator (`archisodevice=/dev/sr0`), which the launcher auto-detects. Log in at the `archiso login:` prompt as `root` with an empty password (press Enter), then run `archinstall` normally and choose GRUB as the bootloader plus your user/password. The installed system will have `console=tty0 console=ttyS0,115200`, GRUB serial terminal settings, and `serial-getty@ttyS0.service` enabled automatically. When installation finishes, quit QEMU with **Ctrl+A, X**, then run `./Scripts/start-vm.sh` without `--iso` and log in as the user you created. (`root`/blank is live-ISO only; a manual install without `archinstall` does not get the hook.)

For a manual Arch install (without `archinstall`), run these inside `arch-chroot /mnt`: add `console=tty0 console=ttyS0,115200` to `GRUB_CMDLINE_LINUX_DEFAULT` in `/etc/default/grub`, append `GRUB_TERMINAL_INPUT="console serial"`, `GRUB_TERMINAL_OUTPUT="console serial"`, and `GRUB_SERIAL_COMMAND="serial --unit=0 --speed=115200"` to `/etc/default/grub`, run `grub-mkconfig -o /boot/grub/grub.cfg`, then run `systemctl enable serial-getty@ttyS0.service`.

---

## Installing a desktop application

Use a separate cloned folder with `profiles/desktop-app.conf`:

```bash
cp profiles/desktop-app.conf Scripts/vm.conf
# install XFCE inside the guest (select it in the Debian installer, or):
sudo apt install -y xfce4
# install the application from its official package:
sudo apt install ./<application>.deb
```

Run daily with `./Scripts/start-vm.sh --gui` (or `./Scripts/start-vm.sh` once
`DEFAULT_DISPLAY_MODE="gui"` is set in `Scripts/vm.conf`). The GTK window shows
the guest desktop; the serial console remains available in the launching
terminal.

---

## Web browsing

### In the CLI-only VM

```bash
sudo apt install -y lynx w3m links curl wget
lynx https://example.com
```

This is text-only: no JavaScript, images, video, or modern web apps. Many
sites break. `curl` and `wget` are reliable for APIs and downloads.

### Recommended

Use your **host browser** for real browsing, or a separate GUI VM with a
desktop environment. Do not expect a normal browser experience in the
headless VM.

---

## Limitations of a CLI-only VM

- No graphical applications, desktop, mouse, or GPU acceleration.
- Web browsing is text-only; OAuth-in-browser flows often need device-code
  approval on the host.
- No GUI installers — all setup is via terminal.
- File transfer is only through `workspace/`.
- No image viewing or screenshots without extra tools.
- Shared clipboard is disabled for isolation.
- **Gain:** much smaller attack surface — no X11/Wayland, no SSH, no extra
  daemons, fewer packages, fewer resources.

---

## Customizing

Edit `Scripts/vm.conf` or copy a profile. Precedence: defaults → `Scripts/vm.conf` → profile → flags.

```bash
VM_LABEL="main"       # disk becomes Scripts/<VM_LABEL>-guest.qcow2
RAM="4G"
CPUS="2"
DISK_SIZE="40G"
DEFAULT_DISPLAY_MODE="headless"
DEFAULT_OFFLINE=0
DEFAULT_EPHEMERAL=0
DEFAULT_RO_SHARE=0
```

The VirtioFS tag is intentionally fixed at `cell_share` in `Scripts/start-vm.sh`.

To enlarge the disk: shut down, `qemu-img resize Scripts/<VM_LABEL>-guest.qcow2 +20G`,
then grow the guest filesystem with `growpart` + `resize2fs`.

---

## Troubleshooting

**"Tool missing" although apt says installed.** Commands are resolved by name
or common Debian paths (`/usr/libexec/virtiofsd`). Run `./Scripts/install-deps.sh --check`.

**`/dev/kvm is not accessible` error.** Your user needs read and write permissions
on `/dev/kvm`. Run `sudo usermod -aG kvm "$USER"`, then log out and back in.

**No output in headless mode.** Guest needs `console=ttyS0`; see Part 2.1.
Capture output with `./Scripts/start-vm.sh 2>&1 | tee boot.log`.

**Cannot quit serial session.** Ctrl+A, release, then X.

**Host terminal floods with `35;...M` or `[<...M` characters after closing QEMU.** A full-screen TUI inside the guest enabled mouse tracking and QEMU was force-closed (e.g., via the GTK window's **X** button) before the app could reset the terminal. Run `reset` (or use **Terminal → Reset** in your terminal emulator's menu; press `Ctrl+J` before and after `stty sane` if `Enter` is unresponsive).

**Keys trapped in fullscreen, mouse won't release, or no scrollback in the GTK window.** See [QEMU GTK cheat sheet](QEMU-GTK-CHEAT-SHEET.md) §3–§4 for the host-vs-guest key table, grab escapes, and scrollback options.

**`touch /mnt/workspace/...` says "Read-only file system".** Expected when launched with `--ro-share`; relaunch without it to write files from the guest to the host share.

**`mount -t virtiofs cell_share /mnt/workspace` fails.** Check
`ls -l Scripts/.virtiofsd-<VM_LABEL>.sock` while running, and that the external
drive is attached. The tag is always `cell_share` with an **underscore**. A
hyphen (`cell-share`) or any other spelling produces
`virtio-fs: tag <cell-share> not found`.

**Boot enters emergency mode with "Failed to mount mnt-workspace.mount".**
This means the guest fstab tried to mount a tag the host is not advertising.
The log shows the exact mismatch — for example the host advertises
`cell_share` while the guest asks for `cell-share`. With `nofail` in the fstab
line this becomes a warning instead of an emergency.

If root has no password, recovery mode cannot open a root shell:
`Cannot open access to console, the root account is locked`. Pressing Enter
only continues the boot and repeats the failure. Fix it one of these ways:

1. **Offline from the host** (VM shut down):
   ```bash
   sudo apt install libguestfs-tools
   sudo virt-customize -a Scripts/<VM_LABEL>-guest.qcow2      --edit '/etc/fstab:s/cell-share/cell_share/'
   ```
2. **GRUB `init=/bin/bash`**: at the GRUB menu press `e`, append
   `init=/bin/bash` to the `linux` line, boot with `Ctrl+X`, then:
   ```bash
   mount -o remount,rw /
   sed -i 's/cell-share/cell_share/' /etc/fstab
   sync
   reboot -f
   ```
3. **One-boot mask**: append `systemd.mask=mnt-workspace.mount` to the `linux`
   line, log in as your user, fix fstab, then `sudo mount -a`.

After any fix, verify with `sudo mount -a && echo MOUNT_OK` before rebooting.

**Boot takes minutes at "Loading initial ramdisk".** If `--iso` was used,
you are booting the installer again. If not, the installed kernel may lack the
console setting — Part 2.1.

**`--cli-install` cannot extract the installer.** Install `libarchive-tools`,
then check paths with `bsdtar -tf ISO/your.iso | grep -iE 'vmlinuz|initrd'`.

---

## Daily checklist

1. Attach the external drive; `cd` into `portable-console-cell/`; run `./Scripts/install-deps.sh --check` once.
2. `./Scripts/start-vm.sh` (headless) or `./Scripts/start-vm.sh --gui` (window).
3. Inspect repo instruction files before running a program.
4. Work only inside `/mnt/workspace`.
5. For untrusted repositories: `./Scripts/start-vm.sh --offline --ephemeral`.
6. Quit with Ctrl+A, X; restore `clean-baseline` with `qemu-img` if needed.

---
Copyright (c) 2026 Michael Rivera
