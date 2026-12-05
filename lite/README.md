# Monitor App (lightweight rebuild)

A small app that shows the health of every one of your devices: battery, CPU,
memory, disk and network, plus a plain-English status ("Online",
"Syncthing stopped", "Offline", "Network split").

It has no server, no database, no pairing and no networking code of its own:

* **Syncthing** moves the data. Each device writes its own small files into one
  shared folder, and Syncthing copies them directly between your devices. Phones
  and tablets sync with each other with no computer on.
* **Tailscale** answers "is it alive?". Each device checks the others' Syncthing
  port over Tailscale and writes down what it saw. Comparing what every device
  sees tells a device that is off apart from one whose Syncthing stopped, and
  spots a split network.

## Set up a device (once)

1. Install it (see the release's "Which file do I need?" table).
2. Point the app at a folder Syncthing shares between your devices. Either a
   subfolder of a folder you already share (e.g. `Infrastructure/Monitor`; set it
   under Setup > Monitor folder), or a new Syncthing folder with
   **Folder ID `monitor-app`**. The default path is
   shown in the app under Setup (Windows: `C:\Monitor App\Sync` if `C:\Monitor App`
   exists, else `%USERPROFILE%\Monitor`; Linux: `~/Monitor`; Android:
   `/storage/emulated/0/Monitor`). Share it with your other devices.
3. Android only: in the app's Setup, allow "All files access" and
   "Unrestricted" battery. Syncthing-Fork must be installed.
4. Server with no screen: run the collector in Docker
   ([packaging/docker/README.md](packaging/docker/README.md)), or install the
   .rpm/.deb and `sudo loginctl enable-linger <user>` so it runs without a sign-in.

## What runs, and what it costs

| Piece | Where | When | Budget (self-measured, logged) |
|---|---|---|---|
| `monitor-agent` | Windows, Linux, Docker | starts at sign-in (Docker: with the server), one cycle a minute, sleeps in between | under 40 MB, under 300 ms CPU per cycle (it restarts itself once at start with a small young-object space, `DART_VM_OPTIONS`; `MONITOR_VM_OPTIONS=off` skips that) |
| Alarm collector | Android | system alarm every 60 s (screen on) or 5 min (screen off; Android stretches this to about 9 min when the phone is idle), then exits | under 5 s and 500 ms CPU per run |
| The app | everywhere | only while open; reads the folder every 10 s, nothing in the background | under 150 MB (Android 250 MB: it counts the screen's graphics buffers) |

**Live while you look.** While the app is open on any device it keeps a small
file in `watch/`. Every collector that sees it goes live: computers and servers
every 10 s, Android every 15 s when its screen is on or it is charging (an
idle phone on battery stays at its resting rate). History stays at one line a
minute. The file expires 90 s after the app closes, and everything returns to
the resting rate by itself.

Breaking a budget writes `OVER BUDGET` into that device's `log.txt`, which
syncs like everything else.

## Screens

* **Room**: the app opens here when the Monitor folder is available. Tap a
  rack to walk up to it, then tap a unit to see it closer
  (Details opens its page), tap a monitor and then its screen to see that
  computer's state. Back steps out one level. With no room saved yet it
  shows a first guess made from your devices (corner desk, a rack on each
  wall). In **Edit**, drag objects, add more from the tray, and tap an
  object to change its size, facing, linked device, or rack contents.
  Tap a wall or the floor to preview its finish and use **Apply finish** to
  save it. On walls, you can apply one finish to both sides. Use the grid button to
  see the floor plan. The room is saved in `model/rooms/` and appears on
  other devices after sync. The toolbar opens the device overview and
  Setup.

* **Terminal**: at a linked monitor, tap the glass or choose **Terminal**, then confirm the
  SSH session to an eligible computer on the tailnet. The touch key strip
  has Esc, Tab, Ctrl and arrow keys. Swipe it sideways for punctuation.
  Back or the room toolbar's close button ends the session.

* **Things and spaces**: open **More things** in the room editor to browse
  furniture, equipment drawn from makers' spec sheets, and your own shapes.
  Preview a shape and see where its dimensions came from. Tap the room's
  name to switch to a project space. [Shape file guide](../docs/SHAPES.md).

* **UPS and disk health**: the room and the device overview show the UPS
  power source, charge and runtime when available. Tap the readout for
  details. Recent disk warnings appear in the device overview. Disk
  temperature and rated endurance appear on its host's page.

* **Projects**: start a draft with a name, then add a rack, equipment, and
  tasks as details become available. Tap a rack unit to place equipment or
  record its height and decide on a position later. Link a placement to
  inventory or a monitor report. **Save project** keeps a revision in the
  Monitor folder. **Copy plan** includes the layout, equipment, checklist,
  and the units and sources of recorded quantities. **Depth** is a straight
  side view that marks the front and rear boundaries, the rack units, and
  any equipment that extends beyond either edge.

* **Inventory**: find and edit equipment, capture a proposed item by name,
  or add reported equipment to owned inventory from its device page.
  Properties show their units and source. If the same field changed elsewhere
  while you were editing, your input stays in the editor so you can review it.

* **Device overview**: the network in one line, then every device as a card, or as a
  **map** (the button next to Setup): devices as nodes, lines coloured by
  whether each pair reaches the other. Tap a line to read what each side sees.
  Drag the timeline under the map back up to 24 hours to see the network then.
  The live map and device details show artwork from a device's linked front
  rack slot when the saved room has it.
* **A device, opened up**: the device in the middle and its parts around it
  (battery, processor, memory, storage, network, links, and any extra readings
  it publishes), each with its value and live line.
  Hosts that report Docker Compose projects show a **Services** section with
  each container's reported state, health check, and published web interface.

  Under Patterns, open **Pattern history** to see daily recorded summaries
  for that device, with dates and gaps where a pattern was unavailable.
  UPS pages also show the reading source and their own power patterns when
  the collector has recorded them.
* **A part**: its live chart since the app opened, its history (24 h, 7 days,
  a year) with low, average and high, its details, and anything else on that
  device that needs a look.

* **A part**: its live readings, details, and history over 24 hours, seven days,
  or a year. The archive strip shows where samples exist. The seven-day and
  year charts show hourly and daily averages. Reload archive reads newly
  synced files, and Explain collection gaps checks the available detail.
* **Notifications (phones and tablets)**: on another device's page, switch on
  "Notify me on this phone". The phone then tells you once if that device
  stops reporting for 30 minutes, or its Syncthing folder stays not up to date
  for 15 minutes. It costs nothing extra: it is checked at the end of each
  normal collection run. From 2.6.9 each switch is kept as two rules in
  `rules/`, so a computer does the watching (see below). Until a 2.6.9
  computer is running, the phone checks these itself.

## Rules and notifications (2.6.9+)

* **Rules.** Each rule is a file, `rules/<id>.json` (FORMAT.md "Rules"),
  saying when, about what, and what to do: notify, add a note to history, or
  send a control. A rule fires once per episode and is judged by one device,
  so it never fires twice. Every firing is written to
  `rules/<id>/fired/<device>.jsonl` with the reason.
* **Notifications.** Every device shows each new firing meant for it once:
  a toast on Windows, a desktop notification on Linux, a notification on
  Android. Servers without a desktop show nothing.
* **Ready-made rules**, all switched off at first: a device stopped reporting,
  UPS on battery, disk over 90 %, container unhealthy, DNS not answering,
  Syncthing folder stuck. Until the app has a rule screen, turn one on by
  changing `"enabled": false` to `true` in its file.
* **Location (phones, 2.7+)**: off by default. Once switched on in the app,
  the phone adds its rough position (about 1 km) from what Android already
  knows. Every device in the folder can read it.

## Optional extras (each off until you set it up)

* **Disk health (SMART, 2.7.1)**: a small read-only timer on a Linux host
  shares each disk's health with the collector
  (`packaging/linux/smart-export.sh`; steps in packaging/docker/README.md).
* **Shops (2.7.1-2.7.3)**: one computer named in `model/fetch.json` fetches
  offers once a day through official shop APIs (eBay needs a developer key
  in that computer's own `keys.json`). It keeps price history, writes
  `price.below` / `price.instock` events for rules, answers "find me one"
  for a project's missing cables, and finds exact-model front photos on the
  maker's site (robots.txt obeyed). FORMAT.md has the files.
* **Local AI (2.7.2)**: with Ollama on a computer, the app can ask for a
  plain-words week summary or an explanation of a finding. Nothing leaves
  your machines.

## Updates

Open **Settings requests** from Setup and updates to see which requests from
this device are waiting, answered, failed, or expired. The host's response
tells you what it actually did.

Setup shows the last reported version and any update reply for each device.
A fresh report confirms the installed version. If a device stops reporting,
Setup shows its last known version and connection status. Batch updates are
available from devices allowed to send settings requests.

Setup and updates > Install. The app downloads the release file, checks it
against the release's SHA256SUMS and hands it to the system installer.

Automatic (2.6.7+, on unless `settings.json` has `"update": {"auto": false}`):

* **Windows**: the collector checks every 6 hours (first 10 minutes after
  sign-in) and installs silently while the app window is closed.
* **Android**: a background job every few hours, on Wi-Fi or another
  unmetered network with the battery not low, installs while the screen is
  off. Android allows this without a tap only when Monitor App installed the
  running version itself; the first time it asks once with a notification.
* **Servers in Docker**: the updater timer (`packaging/docker/update.sh`),
  or by hand `docker compose build --pull --no-cache && docker compose up -d`.
* **Linux packages** (rpm/deb): a root timer the package installs
  (`monitor-lite-update.timer`, 15 minutes after boot, then every 6 hours)
  runs `/usr/lib/monitor-lite/package-update.sh`: newest release, checked
  against SHA256SUMS, installed with dnf or apt. `sh
  /usr/lib/monitor-lite/package-update.sh --check` says what it would do.

## Layout

* `core/`: Dart package: file format, status reasoning (`status.dart`, tested),
  the computer collector (`bin/monitor_agent.dart`), update check.
* `app/`: Flutter app for Android, Windows and Linux. The Android collector is
  `app/android/app/src/main/kotlin/app/monitor/lite/Collector.kt`.
* `packaging/`: Windows installer (Inno Setup), Linux service and desktop files,
  Docker image for servers.
* `FORMAT.md`: the files in the shared folder.

Builds and releases: `.github/workflows/lite.yml` (Actions > Monitor Lite > Run
with a version publishes `lite-v<version>`).

## Replacing the old Monitor App

Version 2.0.0 and later replace the old .NET app in place:

* **Android:** same app id (`app.monitor.selfhosted`) and signing key, higher
  version, so the APK installs as an update. On first start it deletes
  everything the old app kept in its private storage.
* **Windows:** the installer finds the old app (its MSI, the `MonitorApp`
  service, the `MonitorAppUpdate` task, `Program Files\MonitorApp`,
  `ProgramData\MonitorApp`, `LocalAppData\MonitorApp`) and removes it, after one
  Windows "Yes" prompt. The log is `%TEMP%\monitor-app-remove-old.log`.
* **Fedora/Ubuntu:** the package is named `monitor-app` with a higher version,
  so it upgrades over the old package, then stops the old services and removes
  `/var/lib/monitor-app`, `/etc/monitor-app` and the `monitor-app` user.
