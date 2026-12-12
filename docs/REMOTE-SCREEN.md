# Remote screen from a monitor

Roadmap row 31d. Wilson (2026-12-01): "click onto monitors to engage in a
graphic ssh session". In the room view, a monitor is linked to the computer
whose screen it is (`shows`, FORMAT.md "Rooms"). Walking up to it already
shows that computer's live state on the glass. This document is the next
step: tapping the glass opens a real session to that computer, inside the
app, without leaving the room. Security is paramount, so it was reviewed
with Wilson before any code.

**Built so far (2026-12-01):** the terminal. At a monitor's screen, the
info card offers **Terminal** when the computer it shows is one of the
allowed targets and has published a tailnet address (else it says why).
The confirm shows who to sign in as and which key; the session runs in
xterm.dart over dartssh2 on the glass, with the touch key row; it closes
after 10 minutes without input and when the app leaves the screen, and
reconnects up to three times, saying so. Computers publish their host key
fingerprints (reading `ssh.hostKeys`, public keys only); a key that
doesn't match is refused, a computer that published none is asked about
once and pinned on this device. Code: `lite/core/lib/src/remote.dart`
(rules), `lite/app/lib/src/remote/` (keys, pins, connection, terminal,
confirm). Tested against a real SSH server (paramiko) for sign-in, the
shell, the first-key prompt, a changed key, a declined key, an unknown
client key, and leaving the app. **Desktop button (built, waiting for Guacamole):** on wc-desktop's
monitor the card offers "Desktop". The app looks for Guacamole at
`http://<wc-beta's tailnet address>:8085/guacamole/` (or
`model/remote.json` `"guacamole"`, tailnet addresses only). While nothing
answers there it says "The desktop isn't set up yet" with where the steps
are (`lite/packaging/guacamole/README.md`), and opens nothing. Once
Guacamole runs, it asks in the app, then opens that computer's
connection (`#/client/...`, named like the computer in user-mapping.xml)
in the browser. Guacamole asks for its own sign-in. Wilson 2026-12-01: he
won't set Guacamole up soon, so the button waits. Opening in the browser
on every device for now: Flutter has no web view on Linux. Drawing it on
the glass (Guacamole's own protocol) is a later step.

## What Wilson gets

> **Since 2026-12-11** (Wilson: a mock desktop instead of a direct SSH
> session): tapping the screen boots a full-screen retro desktop for the
> computer (`lite/app/lib/src/desk`). The SSH terminal below is its
> Terminal program, and the same sign-in also drives Files (SFTP),
> Goodwill Auctions (runs the scraper on the computer) and Deal Sorter
> (Surplus Intelligence's CLI). The keys and confirmation rules below
> are unchanged: the sign-in box is drawn in the desktop's style and
> host keys are still pinned on first use with an in-app confirm.

1. In the room, tap a monitor: the camera glides to its screen (built).
2. Tap the screen: it becomes a live session, drawn on the monitor's glass,
   filling the screen. Back glides out to the room; the session can stay
   open for a short while, then closes on its own.
3. Two kinds, picked per monitor:
   - **Terminal (SSH).** Text, works on every computer that runs an SSH
     server: wc-alpha, wc-desktop, wc-beta, wc-laptop-f. Light enough for the
     phone. The terminal is drawn in the pixel font, in the style kit.
   - **Desktop (graphical).** The computer's real desktop, Fedora KDE
     first (wc-desktop, wc-laptop-f): KDE's own remote desktop (KRdp) over
     RDP. Heavier on the phone.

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
  device). The collector could do this on request instead (open question 3).
* **In-app confirm** (no biometrics): opening a session asks "Open a
  terminal on wc-alpha?" with the computer's name and host key colour.
  Sessions close after 10 minutes without input and when the app goes to
  the background.
* **A lost phone** is handled by removing its line from `authorized_keys`
  (Setup lists every device's key with a "Stop letting this device in"
  action that sends that change as a request to each computer, through
  the existing settings-request path, which already checks who may change
  settings).

## Wilson's direction (2026-12-01 18:45Z)

"A shell of a well-developed solution, prioritizing both terminal ssh and
the Fedora desktop". So Monitor App writes no protocol code of its own: it
wraps mature, widely used open-source pieces and only adds the room, the
monitor glass, the confirm and the key handling. Both kinds come first.

| Part | Wrapped solution | Why |
|---|---|---|
| Terminal (SSH) | `dartssh2` (SSH client) + `xterm.dart` (terminal emulator widget), both TerminalStudio, used by the main Flutter SSH apps | Pure Dart, so the same code on Android, Windows and Linux; the terminal draws inside the monitor's glass in the pixel font; nothing new listens anywhere |
| Fedora desktop | **KDE's own remote desktop server (KRdp, Plasma 6.1+)** on wc-desktop / wc-laptop-f, reached with an **RDP client**: Apache Guacamole (A) or FreeRDP (B), below | Fedora KDE runs Wayland, where VNC-style screen grabbing doesn't work; KRdp shares the real Plasma session through the desktop portal, with its own login. To be checked on wc-desktop before building |

Desktop client: **A, Guacamole on wc-beta** (Wilson chose 2026-12-01
19:32Z). The options as they were put:

* **A. Apache Guacamole** (recommended): a well-developed remote desktop
  gateway (SSH, RDP and VNC) in Docker on wc-beta, bound to its tailnet
  address only, behind its own login. The app shows its HTML5 client on the
  monitor's glass. One integration covers every platform and both kinds;
  it adds one listening service (private network only) that holds the
  RDP passwords.
* **B. FreeRDP** (the standard open-source RDP client) built into the app
  for each platform. Nothing new listens and no gateway holds passwords,
  but it is native code per platform (Android, Windows, Linux) and a much
  bigger job.

Where it is used (Wilson 2026-12-01 18:51Z): "an interface I can use while
away", from the **laptop and the tablet**. So sessions cross the internet
inside the tailnet (often relayed, 50-200 ms), the tablet is touch-only
(an on-screen keyboard row with Esc, Tab, Ctrl and arrows for the
terminal; tap-to-click and two-finger scroll for the desktop), and a
dropped connection reconnects on its own and says so on the glass.

Network (Wilson 2026-12-01 18:47Z): SSH and the rest already run over
Tailscale (his Headscale tailnet), the main network for his servers. So
sessions go only to a device's tailnet address, nothing is opened on any
other interface, and tailnet ACLs decide who can reach which port. Tailscale
SSH (the tailnet itself vouches for the device, no keys) would remove key
handling entirely; whether his Headscale version enforces SSH policies is
to be checked on his server before relying on it. Until then, ordinary SSH
keys over the tailnet.

Keys (Wilson 2026-12-01 18:47Z: "I already have shared keys between the
systems"): the app reuses them. On a computer it uses the key that is
already there (`~/.ssh`, or the running ssh-agent / Windows OpenSSH agent),
read in place, never copied anywhere. A phone or tablet has no key yet:
the app either imports the shared key once (kept in Android's encrypted
private storage) or makes its own and shows the one line to add next to the
shared one; the second is safer (a lost phone is cut off by deleting one
line) and is the default offered.

Otherwise, as before: one SSH key per device, never in the shared folder, an
in-app confirm, sessions close when idle or when the app leaves the
screen. Still open: whether Wilson pastes one key line per computer or the
collector manages `authorized_keys`, and which computers allow sessions.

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

1. ~~Terminal or desktop first~~: both (answered 2026-12-01).
2. ~~Desktop client~~: Guacamole on wc-beta (A) (answered 2026-12-01
   19:32Z).
3. ~~Keys~~: reuse the shared keys already on the systems (answered
   2026-12-01); phones get their own key line by default.
4. ~~Which computers~~: wc-alpha, wc-beta and wc-desktop (answered
   2026-12-01 18:51Z). Laptops, phones and the tablet are clients only.
