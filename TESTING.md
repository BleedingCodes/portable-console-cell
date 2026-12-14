# VM verification before daily use

This is a test plan for the pure-QEMU VM workflow in `Projects/portable-console-cell/`.
Run tests on a **throwaway clone** of the folder, not on your daily VM.

## 1. ISOs to test

Download from official sources, verify checksums, and keep each ISO inside the
test VM folder. Test one at a time.

| ISO | Why test it | Expected `--cli-install` result |
|---|---|---|
| **Debian 13 netinst** (or firmware variant) | Baseline; tests the Debian 13 layout | `install.amd/vmlinuz` + `install.amd/initrd.gz` — works with no changes |
| **Debian 12 netinst** | Tests the older layout | `install.amd64/vmlinuz` + `install.amd64/initrd.gz` — works with no changes |
| **LMDE** | Debian-derived but a different ISO build | Same Debian installer layout — very likely auto-detected |
| **Linux Mint 22 (main edition, live ISO)** | Ubuntu/`casper` layout | `casper/vmlinuz` + `casper/initrd` — may work; if not, use `--gui-install` or set `ISO_KERNEL_PATH`/`ISO_INITRD_PATH` |
| **Ubuntu 24.04 live** | Same `casper` family as Mint | Same as above |
| **Arch Linux** | Completely different installer (`archiso`) | `arch/x86_64/boot/vmlinuz-linux` + `arch/x86_64/boot/initramfs-linux.img` — try auto-detect; override if it fails |
| **Alpine** (optional) | Tests the override variables themselves | Different paths — deliberately needs manual `ISO_KERNEL_PATH`/`ISO_INITRD_PATH` |

**Important:** `--gui-install` should work with **all** of them because it just
boots the ISO. Only `--cli-install` depends on extracting the correct
kernel/initrd. A CLI failure is an ISO-layout issue, not a broken VM.

Inspect paths without sudo:

```bash
bsdtar -tf your.iso | grep -iE 'vmlinuz|initrd|initramfs'
```

On Debian/LMDE, `bsdtar` comes from the package **`libarchive-tools`**
(`sudo apt install libarchive-tools`) — there is no package literally named
`bsdtar` in those repositories.

Verify a Debian download:

```bash
curl -fsSLO https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/SHA256SUMS
sha256sum --ignore-missing -c SHA256SUMS
```

## 2. Expanded trust checklist

### Host readiness
- `./install-deps.sh --check` → all four tools present (and resolved paths shown).
- `ls -l /dev/kvm`; your user is in the `kvm` group (re-login after `usermod`).

### Installation matrix
- Fresh Debian install with `--cli-install` → installer appears as text in the terminal.
- Fresh install with `--gui-install` → GTK window appears.
- One non-Debian ISO → confirm CLI auto-detect works, or GUI works, or the override variables work.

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
- `--headless`: login prompt in the terminal; **Ctrl+A, X** quits QEMU and cleans up `virtiofsd`.
- `--gui`: GTK window opens, and the serial terminal remains usable at the same time.

### Isolation switches
- Normal run: `curl -I https://deb.debian.org` works from the guest.
- `--offline`: same `curl` fails; `ip link` shows no NIC.
- `--ephemeral`: create a file in the guest home, exit, relaunch → file is gone; create one in `/mnt/workspace` → it survives.

### Config, profiles and the fixed tag
- `./start-vm.sh --profile throwaway` → creates `throwaway-guest.qcow2`, tag stays `cell_share`, offline + ephemeral on.
- Put `SHARE_TAG="legacy_tag"` in `vm.conf`, run again → QEMU still advertises `cell_share`.
- Flags beat profiles: a CLI flag overrides the profile default.

### Snapshots and rebuild drill
- After hardening: `qemu-img snapshot -c clean-baseline <VM_LABEL>-guest.qcow2`; make a change, `qemu-img snapshot -a clean-baseline`, verify it reverted.
- Delete the qcow2 and reinstall from scratch → Part 2.3 writes `cell_share` directly; no migration `sed` needed.

### program and hardening
- `terminal program --version` works; device-code `/connect` is approved from the **host** browser.
- Hardening config is loaded (v1 uses `permission`, v2 uses `policies`).
- In a throwaway session, a denied action (e.g. `curl` through the program) is blocked or asks for approval.
- Confirm no persistent service is listening after `terminal program service set disabled true` / standalone use.

### Portability and recovery
- Copy the whole folder to a second USB and boot there → no absolute paths break. Never let two copies share one `*-guest.qcow2`.
- Restore the folder from the private repo to an empty drive → README, scripts, `vm.conf` and all four profiles are present.
- Fstab repair drill: break the tag in a throwaway guest, reboot into emergency
  mode, confirm `Cannot open access to console, the root account is locked`,
  then repair offline with `virt-customize` or via GRUB `init=/bin/bash` and
  verify a normal boot with `MOUNT_OK`.

### Limits to remember rather than test
- VirtioFS `passthrough` means the guest can write that host folder — keep secrets out of it.
- NAT allows outbound traffic — the VM shrinks blast radius but does not prevent exfiltration if the program is compromised.
- Device-code auth still leaves a session token inside the guest; that is unavoidable for a CLI program.
