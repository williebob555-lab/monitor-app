# Remote screen from a monitor (design, not built)

Roadmap row 31d. Wilson (2026-12-01): "click onto monitors to engage in a
graphic ssh session". In the room view, a monitor is linked to the computer
whose screen it is (`shows`, FORMAT.md "Rooms"). Walking up to it already
shows that computer's live state on the glass. This document is the next
step: tapping the glass opens a real session to that computer, inside the
app, without leaving the room. Nothing here is built. Security is
paramount, so this is reviewed before any code.

## What Wilson gets

1. In the room, tap a monitor: the camera glides to its screen (built).
2. Tap the screen: it becomes a live session, drawn on the monitor's glass,
   filling the screen. Back glides out to the room; the session can stay
   open for a short while, then closes on its own.
3. Two kinds, picked per monitor:
   - **Terminal (SSH).** Text, works on every computer that runs an SSH
     server: wc-alpha, wc-desktop, wc-beta, wc-laptop-f. Light enough for the
     phone. The terminal is drawn in the pixel font, in the style kit.
   - **Desktop (graphical).** The computer's real desktop. Fedora KDE and
     Ubuntu use Wayland, so this means the desktop's own remote desktop
     (KDE's KRdp, GNOME Remote Desktop) over RDP, or VNC where that is
     what runs. Heavier; tablet and laptop first.

## How it connects

* **Only over the private network** (Headscale/Tailscale addresses), never
  a public port. The app connects to the address the device writes in its
  own `now.json` (`ts.ip`), and refuses anything outside the tailnet
  ranges.
* **The app is the client; nothing new listens.** The computers already run
  `sshd` (or the desktop's own remote desktop service); Monitor App adds no
  server and no port. Nothing about this goes through the shared folder:
  no keys, passwords or session data are ever written to Syncthing.
* **Host keys are pinned.** First connection shows the host key fingerprint
  next to the one that computer published in its own device file
  (`ssh.hostKeys`, a new public field: public keys only), and connects only
  when they match. A changed key later is refused with a plain sentence.

## Keys and confirmation

Wilson has no screen lock, PIN, Windows Hello or fingerprint on any device
(project rule: never require them).

* **One key per device.** Each phone, tablet and computer makes its own
  Ed25519 key the first time it is used, kept in that device's private
  storage (Android Keystore, Windows DPAPI, the Linux secret service or a
  0600 file), never in the shared folder, never copied between devices.
* **Adding a key to a computer is a visible, one-time step** on that
  computer: the app shows the exact line to add to `~/.ssh/authorized_keys`
  (with a `from="100.64.0.0/10"` restriction and a comment naming the
  device). Option B below automates it.
* **In-app confirm** (no biometrics): opening a session asks "Open a
  terminal on wc-alpha?" with the computer's name and host key colour.
  Sessions close after 10 minutes without input and when the app goes to
  the background.
* **A lost phone** is handled by removing its line from `authorized_keys`
  (Setup lists every device's key with a "Stop letting this device in"
  action that sends that change as a request to each computer, through
  the existing settings-request path, which already checks who may change
  settings).

## Options for Wilson to pick

| Choice | A (recommended to start) | B | C |
|---|---|---|---|
| Session type first | Terminal (SSH) only | Terminal, then desktop | Desktop first |
| Who adds keys | Wilson pastes one line per computer, once | The collector adds/removes them on request (it then writes to `~/.ssh`, a new power) | Tailscale SSH (identity from the tailnet, no keys; Headscale's support for it is partial) |
| Which user | Wilson's own login | a restricted `monitor` user with a fixed command | per monitor |

Recommendation: **A, A, Wilson's own login** first. It needs no new
privileged code, adds nothing that listens, and the whole trust change is
one line per computer that Wilson can read. Desktop sessions follow once
terminals work on the phone within budget.

## Budgets

A session only runs while it is on screen. Terminal: under 20 MB and no
redraw without output. Desktop: frames only while visible, reduced to the
monitor's size on the phone. Nothing runs screen-off; closing the app
closes the session.

## Not in scope

Running commands from rules or automations, file transfer, port
forwarding, sessions to phones, and anything reachable from outside the
private network.

## Open questions for Wilson

1. Terminal first, or is the graphical desktop the point?
2. OK to paste one key line per computer, or should the app manage keys
   (option B, a new power for the collector)?
3. Which computers should be reachable this way at all?
