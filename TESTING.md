# VM verification before daily use

This is a test plan for the pure-QEMU VM workflow in `portable-console-cell/`.
Run tests on a **throwaway clone** of the folder, not on your daily VM. All
commands below assume your working directory is the root `portable-console-cell/`
folder.

## 1. ISOs to test

Download from official sources, verify checksums, and keep each ISO inside the
`ISO/` subfolder of the test VM folder. Test one at a time.

| ISO | Why test it | Expected `--cli-install` result |
|---|---|---|
| **Debian 13 netinst** (or firmware variant) | Baseline; tests the Debian 13 layout | `install.amd/vmlinuz` + `install.amd/initrd.gz` — works with no changes |
| **Debian 12 netinst** | Tests the older layout | `install.amd64/vmlinuz` + `install.amd64/initrd.gz` — works with no changes |
| **LMDE** | Debian-derived live ISO | `live/vmlinuz` + `live/initrd.lz` (or `live/initrd.img`) — layout auto-detected; `--cli-install` boots a live serial shell (user `mint`, blank password), not an installer — use `--gui-install` to install |
| **Linux Mint 22 (main edition, live ISO)** | Ubuntu/`casper` layout | `casper/vmlinuz` + `casper/initrd.lz` (or `casper/initrd`) — layout auto-detected; `--cli-install` boots a live serial shell (user `mint`, blank password), not an installer — use `--gui-install` to install |
| **Ubuntu 24.04 live** | Same `casper` family as Mint | Same as above |
| **Arch Linux** | Completely different installer (`archiso`) + automatic serial hook | `arch/boot/x86_64/vmlinuz-linux` + `arch/boot/x86_64/initramfs-linux.img` — layout auto-detected; archiso append auto-set; launcher injects an archiso `script=` hook so plain `archinstall` gets post-install serial GRUB + `serial-getty@ttyS0` with no extra files |
| **Alpine** (optional) | Tests the override variables themselves | Different paths — deliberately needs manual `ISO_KERNEL_PATH`/`ISO_INITRD_PATH` |
| **Fedora Everything (netinst)** | Fedora/Anaconda pxeboot layout + serial install path | `images/pxeboot/vmlinuz` + `images/pxeboot/initrd.img` — layout auto-detected; when `ISO_APPEND` is at its default the launcher also sets `ISO_APPEND="inst.text console=ttyS0,115200n8"` automatically (override `ISO_APPEND` in `Scripts/vm.conf` for custom installs) |
| **Fedora Workstation (Live GUI)** | Common Fedora desktop Live ISO | Not a CLI-install target; boot/install via `--gui-install`. |

**Important:** `--gui-install` should work with **all** of them because it just
boots the ISO. Only `--cli-install` depends on extracting the correct
kernel/initrd. A CLI failure is an ISO-layout issue, not a broken VM.

Inspect paths without sudo:

```bash
bsdtar -tf ISO/your.iso | grep -iE 'vmlinuz|initrd|initramfs'
```

On Debian/LMDE, `bsdtar` comes from the package **`libarchive-tools`**
(`sudo apt install libarchive-tools`) — there is no package literally named
`bsdtar` in those repositories.

Verify a Debian download:

```bash
cd ISO
curl -fsSLO https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/SHA256SUMS
sha256sum --ignore-missing -c SHA256SUMS
cd ..
```

## 2. Expanded trust checklist

### Host readiness
- `./Scripts/install-deps.sh --check` → all four tools present (and resolved paths shown), plus `/dev/kvm` readable and writable.
- `ls -l /dev/kvm`; your user is in the `kvm` group (re-login after `usermod`).

### Installation matrix
- Fresh Debian install with `--cli-install` → installer appears as text in the terminal.
- Fresh install with `--gui-install` → GTK window appears.
- One non-Debian ISO → confirm CLI auto-detect works, or GUI works, or the override variables work.
- Arch: `./Scripts/start-vm.sh --cli-install --iso ./ISO/archlinux.iso` → log in as `root` (blank password), run `archinstall` normally (choose GRUB and create a user), finish, quit with Ctrl+A, X, then `./Scripts/start-vm.sh` without `--iso` → GRUB/kernel output and serial login appear; the created user can log in.
- Arch hook confirmation in live guest: `ls -l /usr/bin/archinstall.orig` exists and `archinstall --help` still works.
- Arch installed guest confirmation: `cat /proc/cmdline` contains `console=ttyS0,115200` and `systemctl status serial-getty@ttyS0.service` is active.

### Shared folder and console
- In guest: fstab line is exactly
  `cell_share /mnt/workspace virtiofs defaults,nofail 0 0` — underscore, not hyphen.
- In guest: `sudo mount -a && echo MOUNT_OK` → prints `MOUNT_OK` before any reboot.
- In guest: `mount | grep cell_share` → VirtioFS mount is present.
- Write a file in guest `/mnt/workspace`, see it on host `workspace/`; write on host, see it in guest.
- Reboot guest → the fstab mount returns automatically.
- Negative test in a throwaway guest: change the tag to `cell-share`, confirm
  `mount -a` fails with `tag <cell-share> not found`, restore `cell_share`, and
  confirm `nofail` prevents emergency mode on reboot.

### Interfaces
- `--headless`: login prompt in the terminal; **Ctrl+A, X** quits QEMU and cleans up `virtiofsd` and `Scripts/.virtiofsd-<VM_LABEL>.sock`.
- `--gui`: GTK window opens, and the serial terminal remains usable at the same time.
- On a CLI-only guest (installed via `--cli-install` with no desktop environment): confirm the GTK window opens to a CLI login (`tty1`), **Alt + Left/Right Arrow** cycles through `tty1`–`tty6`, and both the serial terminal and GTK TTYs can run independent sessions simultaneously.
- GTK window has one tab (`-parallel none`); `Ctrl+Alt+2` does nothing, `Ctrl+Alt+1` returns to the display.
- Use `QEMU-GTK-CHEAT-SHEET.md` §5 for the full 2-terminal verification checklist.


### Isolation switches
- Normal run: `curl -I https://deb.debian.org` works from the guest.
- `--offline`: same `curl` fails; `ip link` shows no NIC.
- `--ephemeral`: create a file in the guest home, exit, relaunch → file is gone; create one in `/mnt/workspace` → it survives.
- `--ro-share`: `touch /mnt/workspace/ro-test` in the guest fails with `Read-only file system`; reading files in `/mnt/workspace` still works. Relaunch without `--ro-share` and the same `touch` succeeds (write access preserved by default).

### Config, profiles, validation, and the fixed tag
- `./Scripts/start-vm.sh --profile throwaway` → loads `profiles/throwaway.conf`, creates `Scripts/throwaway-guest.qcow2` and `Scripts/.virtiofsd-throwaway.sock`, tag stays `cell_share`, offline + ephemeral on. (Note: install an OS onto `throwaway-guest.qcow2` or copy an existing installed `.qcow2` before booting without `--iso`.)
- Put `SHARE_TAG="legacy_tag"` in `Scripts/vm.conf`, run again → QEMU still advertises `cell_share`.
- Put `VM_LABEL="../bad"` in `Scripts/vm.conf` → launcher rejects it with `Invalid VM_LABEL`.
- Flags beat profiles: a CLI flag overrides the profile default.
- Missing flag values (`./Scripts/start-vm.sh --iso` or `--profile` with no argument) → prints a clear error message instead of a shell `shift` crash.
- Duplicate launch guard: launching a second instance with the same `VM_LABEL` while running exits cleanly with `Another VM (...) is already using ...`.

### Snapshots and rebuild drill
- After hardening: `qemu-img snapshot -c clean-baseline Scripts/<VM_LABEL>-guest.qcow2`; make a change, `qemu-img snapshot -a clean-baseline Scripts/<VM_LABEL>-guest.qcow2`, verify it reverted.
- Delete the qcow2 and reinstall from scratch → Part 2.3 writes `cell_share` directly; no migration `sed` needed.

### Program and hardening
- `<program> --version` works; device-code login is approved from the **host** browser.
- Hardening config is loaded.
- In a throwaway session, a denied action (e.g. `curl` through the program) is blocked or asks for approval.
- Confirm no persistent service is listening on the host after exiting QEMU.

### Portability and recovery
- Copy the whole folder to a second USB and boot there → no absolute paths break. Never let two copies share one `*-guest.qcow2`.
- Restore the folder from the private repo to an empty drive → README, scripts, `Scripts/vm.conf` and all four profiles are present.
- Fstab repair drill: break the tag in a throwaway guest, reboot into emergency
  mode, confirm `Cannot open access to console, the root account is locked`,
  then repair offline with `virt-customize` (`sudo virt-customize -a Scripts/<VM_LABEL>-guest.qcow2 ...`) or via GRUB `init=/bin/bash` and
  verify a normal boot with `MOUNT_OK`.

### Limits to remember rather than test
- VirtioFS `passthrough` means the guest can write that host folder — keep secrets out of it.
- NAT allows outbound traffic — the VM shrinks blast radius but does not prevent exfiltration if the program is compromised.
- Device-code auth still leaves a session token inside the guest; that is unavoidable for a CLI program.
