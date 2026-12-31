# QEMU GTK window cheat sheet — `portable-console-cell` (Debian 13 CLI guest)

> Companion to [README.md](README.md) — Part 3, "Daily interfaces".

Applies to this exact setup (with `-parallel none`, `--sandbox=namespace`, and opt-in `--ro-share`):

```
./Scripts/start-vm.sh --cli-install --iso ./ISO/debian-13-netinst.iso   # one-time install
./Scripts/start-vm.sh --gui                                            # daily, 2 terminals
```

`Scripts/start-vm.sh` launches `--gui` with:

```bash
DISPLAY_ARGS=(-display gtk -serial mon:stdio)
PORT_ARGS=(-parallel none)
```

and starts `virtiofsd` with `--sandbox=namespace`, adding `--readonly` only when
`--ro-share` is passed.

That means:

| Window | What it actually is |
|---|---|
| **Terminal 1** (the terminal you launched the script from) | QEMU `-serial mon:stdio` — guest `ttyS0` plus QEMU monitor multiplexed with `Ctrl+A` |
| **Terminal 2** (the GTK window) | Guest VGA display — Linux virtual consoles `tty1`–`tty6`, no desktop environment |
| GTK **VTE tab** (Monitor / Serial / `parallel0`) | **None** — `-parallel none` removes the old dead `parallel0` tab; a Monitor or Serial tab would require `-monitor vc` or `-serial vc` |

---

## 1. QEMU GTK host shortcuts

All of these are handled by QEMU's GTK frontend *before* keys are forwarded to the guest — as long as the host window manager doesn't intercept `Ctrl+Alt+…` first.

| Keys | Action |
|---|---|
| **Ctrl+Alt+F** | Toggle QEMU fullscreen (press again to leave fullscreen — confirmed working) |
| **Ctrl+Alt+G** | Toggle input grab (keyboard + mouse). Clicking inside the GTK window grabs input; this releases it |
| **Ctrl+Alt+M** | Toggle the menubar (works even while fullscreen — use the menu if shortcuts are eaten) |
| **Ctrl+Alt+1** | Switch to the target system display (the GTK tab / tty1–tty6) |
| **Ctrl+Alt+2** | **Does nothing in this repo** — `-parallel none` removes the old `parallel0` VTE tab (see §2b). Only exists if you explicitly add `-monitor vc` or `-serial vc` |
| **Ctrl+Alt+3** | Serial port tab *(only exists with a second `-serial vc`)* — in this repo there is no 3rd tab, so it does nothing |
| **Ctrl+Alt++** / **Ctrl+Alt+-** | Zoom in / out (graphical display tab) |
| **Ctrl+Alt+0** | Best fit / unscaled dimensions |
| **Ctrl+Alt+Q** | Quit QEMU (`Machine → Quit`) — clean shutdown from the GTK side |
| **Mouse wheel** on display tab | Forwarded to the guest as wheel input, **not** scrollback. With `Ctrl+Alt` held: zoom |
| **View → Detach Tab** | Pop a console tab into its own window (that window gets its own `Ctrl+Alt+G`) |

QEMU's manual also lists `Ctrl+Up`, `Ctrl+Down`, `Ctrl+PageUp`, `Ctrl+PageDown` for "moving in the back log" — those belong to older/non-VTE frontends. In the GTK VTE tabs the bindings are `Shift+PageUp`/`Shift+PageDown`, mouse wheel, and the scrollbar.

**Host-desktop conflicts:** GNOME/Cinnamon/KDE may reserve some `Ctrl+Alt+…` combos (workspaces, VT switching). If a shortcut "does nothing", use the menubar with the mouse: `Ctrl+Alt+M` → **View → Fullscreen / Grab Input**, **Machine → Quit**.

---

## 2. Keys forwarded to the guest (Debian 13 CLI / tty1–tty6)

| Keys | What happens |
|---|---|
| **Alt+Left** / **Alt+Right** | Previous / next virtual console (`tty1`–`tty6`) — same as `Alt+F1`…`Alt+F6` |
| **PageUp** / **PageDown** (no modifier) | Only scrolls a **TUI app that is currently running** (`opencode`, `less`, `vim`, `htop`, etc.) in its own alternate screen. Not terminal scrollback |
| **Shift+PageUp** / **Shift+PageDown** | **Nothing in tty1–tty6.** Linux removed VT software scrollback in kernel 5.9; Debian 13 uses a 6.x kernel |
| **Ctrl+Alt+F1…F12** | Usually caught by the host X server/Wayland as a *host* VT switch, not sent to the guest |

### 2b. Why `Ctrl+Alt+2` does nothing (the old `parallel0` tab) vs `Alt+Left`/`Alt+Right`

These two key sets operate at completely different layers:

| | `Ctrl+Alt+2` | `Alt+Left` / `Alt+Right` (or `Alt+F1`…`F6`) |
|---|---|---|
| Handled by | **Host QEMU GTK frontend** (notebook tab switch) | **Guest Linux kernel** (VT switch) |
| Switches between | QEMU chardev tabs in the host window | `tty1`–`tty6` login sessions inside the guest |
| In this repo | **No tab 2**: `PORT_ARGS=(-parallel none)` removes `parallel0`, so `Ctrl+Alt+2` is a no-op. Press **Ctrl+Alt+1** to return to the guest display | Switches the guest's VGA console between 6 independent login shells |
| QEMU docs' standard mapping | `1` = target display, `2` = Monitor, `3` = Serial — assumes default chardevs (`-monitor vc`, `-serial vc`) | Not part of QEMU's mapping |

Why `parallel0` used to appear: QEMU creates a default **parallel** port on a `vc` chardev whenever a graphical display is present and `-parallel` isn't specified. Its VTE tab looked like a second terminal but was wired to the guest's LPT1 (`/dev/lp0`): no getty, no shell, no echo — typed characters went into the parallel data register and were discarded. That tab also appeared in GUI/desktop guests, since no desktop environment runs a shell on LPT1. `-parallel none` removes it for both CLI and desktop installs.

To add a *useful* `Ctrl+Alt+2` tab on the host side, put one of these in `DISPLAY_ARGS` in `Scripts/start-vm.sh` (keep `PORT_ARGS=(-parallel none)`):

```bash
# Monitor prompt in a GTK VTE tab (with scrollback), keeping Terminal 1 serial:
DISPLAY_ARGS=(-display gtk -serial mon:stdio -monitor vc)

# OR: real serial console in a GTK VTE tab (unlimited scrollback, Shift+PageUp):
DISPLAY_ARGS=(-display gtk -serial vc)
#     ^ Terminal 1 loses the serial console; Ctrl+A,X no longer quits (use Ctrl+Alt+Q)
```

---

## 3. Scrolling — where the scrollback actually lives

| Window | Scrollback | How to scroll |
|---|---|---|
| **Terminal 1** (launcher / serial `ttyS0`) | **Host terminal emulator's** buffer (QEMU has none here) | `Shift+PageUp` / `Shift+PageDown`, mouse wheel, scrollbar — or your emulator's own binding. Increase the profile's scrollback to *Unlimited* if it's short. **Note:** `Ctrl+A` is QEMU's monitor escape here (`Ctrl+A`, then `X` quits the VM), so don't use a `Ctrl+A`-prefixed `screen`/`tmux` in this window |
| **Terminal 2** (GTK window / guest `tty1`) | **None** — Debian 13 kernel has no VT scrollback | Run `tmux` or `screen` inside the guest (see below), pipe output through `less`, or redirect to a file (`cmd > /mnt/workspace/out.log 2>&1`) and read it from the host |
| Optional **GTK Serial VTE tab** (if you switch to `-serial vc`) | **Unlimited** (QEMU sets `vte_terminal_set_scrollback_lines(..., -1)`) | `Shift+PageUp` / `Shift+PageDown`, mouse wheel, scrollbar |
| Optional **GTK Monitor VTE tab** (if you add `-monitor vc`) | **Unlimited** (same VTE widget) | `Shift+PageUp` / `Shift+PageDown`, mouse wheel, scrollbar |

### Getting scrollback inside the GTK tty1 window

```bash
sudo apt install tmux          # one-time, inside the guest
tmux
# scroll:  Ctrl+b   then [   then PageUp / PageDown / arrow keys
# exit scroll/copy mode:  q
# detach:  Ctrl+b   then d
```

With GNU `screen` instead: `Ctrl+a`, `Esc` → PageUp/PageDown → `Esc` to leave copy mode.

### Optional: native scrollback in a GTK tab

Edit `DISPLAY_ARGS` in `Scripts/start-vm.sh` (host side):

```bash
DISPLAY_ARGS=(-display gtk -serial vc)   # keep PORT_ARGS=(-parallel none)
```

- You gain a **Serial** tab in the GTK window with unlimited scrollback (`Shift+PageUp`, wheel, scrollbar), alongside the `tty1` display tab.
- Trade-offs: Terminal 1 no longer has the serial console, and **`Ctrl+A, X` no longer quits QEMU** — use `Ctrl+Alt+Q` or `Machine → Quit` instead.

---

## 4. Stuck in fullscreen / mouse grabbed — escape plan

Try in this order:

1. **Ctrl+Alt+F** — QEMU's fullscreen toggle (same shortcut exits).
2. **Alt+F10** or **F11** — desktop/window-manager fullscreen toggle, in case the WM (not QEMU) went fullscreen.
3. **Ctrl+Alt+M** — show the menubar, then with the mouse: **View → Fullscreen** (untick) and **View → Grab Input** (untick). This works even if `Ctrl+Alt+G` is intercepted.
4. **Super** (Windows key) — on Wayland this opens the compositor Overview and breaks QEMU's grab; close or restore the window from there.
5. **Hard escape (X11 or Wayland):** **Ctrl+Alt+F3** switches to a host text console before QEMU sees the key. Log in and either `pkill -f qemu-system-x86_64` or switch back (`Ctrl+Alt+F2` on X11) and use `xdotool key --clearmodifiers ctrl+alt+f` / `xdotool key --clearmodifiers ctrl+alt+g`.
6. Terminal 1 is still attached to the QEMU monitor: **Ctrl+A**, release, **X** quits QEMU cleanly — if you can get focus back to it.

---

## 5. Second-window test checklist

Run these to verify the 2-terminal trick works as intended (with the `-parallel none` / `--sandbox=namespace` / `--ro-share` adjustments applied):

1. **Independent shells:** in Terminal 1 and in the GTK `tty1`, run `tty; whoami; echo $$`.
   - Expected: `ttyS0` in Terminal 1, `tty1` in the GTK window, different PIDs.
2. **Independent processes:** start `top` (or `htop`) on `tty1`, leave it running, and check Terminal 1 — it should still have a clean shell prompt, and vice versa.
3. **Virtual consoles:** in the GTK window press **Alt+Right**, run `tty` → `tty2`. **Alt+Left** → back to `tty1`. Repeat up to `tty6`.
4. **Fullscreen round trip & clean tab bar:** **Ctrl+Alt+F** → fullscreen; **Ctrl+Alt+F** → windowed again; menubar returns. **Ctrl+Alt+2** does nothing (no dead `parallel0` tab), **Ctrl+Alt+1** returns to the display.
5. **Grab round trip:** click inside the GTK window (input grabbed), **Ctrl+Alt+G** → mouse free to click Terminal 1 / other host apps. If `Ctrl+Alt+G` does nothing, use **Ctrl+Alt+M** → **View → Grab Input**.
6. **Scrolling expectations:**
   - Terminal 1: generate output (`dmesg | head -50` or `ls -R /usr`), then `Shift+PageUp` → host terminal scrollback works.
   - GTK `tty1`: same command, then `Shift+PageUp` → nothing (expected on Debian 13). Start `tmux`, generate output, `Ctrl+b` `[` then PageUp → works.
   - Inside a TUI (e.g. `opencode`): bare PageUp/PageDown scrolls the app's own buffer.
7. **Shared folder:** in either terminal, `mount | grep cell_share`; write a file to `/mnt/workspace` and verify it appears in the host's `workspace/` folder. With `--ro-share`, reading works but `touch /mnt/workspace/ro-test` fails with `Read-only file system` (host-enforced by `virtiofsd --readonly`); relaunch without it to write.
8. **Clean exit:** quit any TUI first, then **Ctrl+A, X** in Terminal 1 (or **Ctrl+Alt+Q** / `Machine → Quit`). Verify `virtiofsd` and `Scripts/.virtiofsd-main.sock` are cleaned up on the host.

---

## 6. Safety traps

- **Don't close the GTK window with its X button while a TUI is running** — it kills QEMU mid-session and leaves mouse-tracking junk (`35;...M`) flooding your host terminal. Exit the TUI first, or shut down cleanly (`sudo poweroff`, `Ctrl+A, X`, `Ctrl+Alt+Q`).
- If the host terminal floods with `35;...M` after a force-close, run `reset` (or Terminal → Reset); if Enter is unresponsive, press `Ctrl+J`, then `stty sane`, then `reset`.
- `Ctrl+A` in Terminal 1 belongs to QEMU's monitor multiplexer: `Ctrl+A`, then `X` quits; `Ctrl+A`, then `?` lists monitor escape commands. Avoid `Ctrl+A`-prefixed host multiplexers there.
- Never run two instances with the same `VM_LABEL` — the launcher guards on `Scripts/.virtiofsd-<VM_LABEL>.sock`.

---

## 7. Useful `-display gtk` options (host `Scripts/vm.conf` / launch flags)

QEMU's GTK backend accepts: `full-screen=on|off`, `show-menubar=on|off`, `show-tabs=on|off`, `grab-on-hover=on|off`, `zoom-to-fit=on|off`, `keep-aspect-ratio=on|off`, `gl=on|off`, `show-cursor=on|off`, `window-close=on|off`, `clipboard=on|off`.

With `-parallel none`, the GTK window has a single display tab, so there is no tab switching to see by default. To get a visible tab bar, add `-display gtk,show-tabs=on` **and** add a VTE tab as in §2b (`-monitor vc` or `-serial vc`), then switch with `Ctrl+Alt+1` / `Ctrl+Alt+2`. `Ctrl+Alt+M` shows the menubar for **View** and **Machine** actions.
