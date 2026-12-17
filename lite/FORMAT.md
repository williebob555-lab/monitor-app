# Shared folder format (version 1)

```
<Monitor folder>/                 any folder Syncthing shares, or a subfolder of one
                                  (e.g. Infrastructure/Monitor)
  devices/<device id>/
    now.json                      latest report, replaced every cycle
    history/detail/YYYY-MM-DD-HH.jsonl   every reading, one file per hour
    history/hourly/YYYY-MM.jsonl         one summary line per hour
    history/daily/YYYY.jsonl             one summary line per day
    history/patterns/YYYY.jsonl          one line of pattern values per day
    log.txt                       the app's own log, kept under 256 KB
    patterns.json                 what its history shows, in words (every 6 h)
    things/<thing id>/            things it hosts: USB UPS, audio interface, Docker
      now.json                    projects and containers (same shape as a device's)
      history/ , params.json      its own history; optional settings from its software
    requests/<id>.json            changes this device asked another device to make
    results/<id>.json             this device's answers to requests it applied
  watch/<device id>.json          {"id","name","until"}: that device's app is open
                                  until "until" (Unix seconds); collectors go live
  settings.json                   shared settings, e.g. {"history": {"detailDays": 7,
                                  "hourlyDays": 365, "dailyDays": 1825, "maxMb": 50},
                                  "update": {"auto": true}} (auto: Windows and
                                  Android install new releases on their own; default true),
                                  "controls": {"allow": ["<device id>", ...]} (who may change
                                  settings; missing = every device, [] = none; lite/SECURITY.md),
                                  "tailscale": {"keepOn": false} (Android stops turning
                                  Tailscale back on when it goes off; default true)
```

A device writes only inside its own `devices/<id>/`, so Syncthing never sees
two writers for one file. On computers `now.json` is written to `.syncthing.now.json.tmp`
(Syncthing's own temp pattern, which it never syncs) and renamed. On Android it
is written in place and its modification time set explicitly: there a renamed
file kept its first write's time, and Syncthing (which compares time and size)
skipped every update of the same size.

The folder is the database: plain files a person can open. Later kinds of
things (non-primary devices, IoT) get their own top-level folder next to
`devices/`, one folder per thing, in the same style. Nothing reads them yet.

## now.json

| Key | Meaning |
|---|---|
| `v` | format version (1) |
| `id`, `name`, `kind` | device id, display name, `windows`/`linux`/`android` |
| `t`, `seq`, `next` | write time (Unix seconds), counter, seconds until the next write |
| `os`, `app`, `machine`, `boot` | system name, app version, hardware key (same for every OS on a dual-boot machine), boot time |
| `battery` | `pct`, `charging`, `plugged`, `tempC` |
| `cpu.pct` / `cpuNote` | whole-device CPU %, or why it is missing (Android) |
| `mem`, `disk` | `used`, `total` bytes |
| `net` | `rxBps`, `txBps`, `type` (`wifi`/`ethernet`/`cellular`/`none`) |
| `ts.ip` | Tailscale address or null |
| `st.up` | Syncthing listening on this device (port 22000) |
| `screen` | `on`/`off` (Android) |
| `peers.<id>` | what this device sees of another: `tcp` (`open`/`refused`/`timeout`/`noip`/`error`), `ping` ms (ICMP), `tcpMs` (computers: TCP handshake time to its port 22000, open or refused; present where ICMP is not allowed, e.g. Docker), `seen` = age in seconds of that device's now.json here |
| `self` | collector cost: `runMs`, `cpuMs` (the collector's own CPU; on Android its collection thread, not the app screen sharing the process), `rssMb`, `over` (broken budgets) |
| `node` | its place in the hierarchy (see "Hierarchy") |
| `controls` | settings anyone may ask it to change (see "Controls") |
| `connected` | things only: `true`, or `false` once unplugged / gone |
| `watch` | names of the devices that have the app open, when written at the live rate |
| `readings` | optional open-ended list: `{key, value, label?, unit?, group?, level?}`; the app shows each group as a part of the device. `level` (`warn`/`fault`) is the device's own judgement and marks the part. Computers publish groups System (maker, model, processor), Sensors (processor temperature, Linux), Tailscale (state, devices online; Linux) and Syncthing (devices connected, folders up to date, which are not), Drives (each drive when there are several) and Containers (Linux with the Docker socket readable). Computers (2.6.9+) add group Unusual when the last hour is far outside what the device usually does at that time of day: `unusual.cpu` / `unusual.mem` / `unusual.temp.cpu`, `level: warn`, value in words ("CPU 70 %, usually 8 % at night"), at most 3 new a day. Every device (computers from 2.6.8, Android too) publishes group Network each cycle: `net.gateway` (router `answers`/`no answer`; not on Windows), `net.dns` (this device's own resolver, `answers`/`no answer`), `net.dnsDirect` (1.1.1.1 or 9.9.9.9), `net.internet` (`reachable`/`no`, a TCP connect to 1.1.1.1:443 or 9.9.9.9:443), each with server and ms in `note`, and `net.ifaces` (`name address, ...`). A Docker host running Pi-hole adds `net.pihole` (`answers`/`no answer`/`stopped`, asked at 127.0.0.1:53, no `level`: Pi-hole serves from one server at a time, so an idle one is normal; one answering anywhere means Pi-hole is fine). A Linux host where Docker runs (its `docker0` network exists) but the collector can't list containers adds `ct.access` = `not visible` with the reason in `note` (2.7.1+). DNS checks ask a random name under example.com so no cache answers; NXDOMAIN counts as working. `assess()` reads these for the network status: "Internet down for everyone", "DNS failing (Pi-hole)" / "DNS failing" (only when a device can't resolve names), "No internet on <device>". `assess().machines` groups the systems of one physical machine (same `machine` key, not phones) into one `Machine` (`current` = the system running now, `others`, `name` "wc-alpha / wc-desktop"); `systemsOf(id)` gives every system id on that machine" |

Missing keys mean "not available"; readers never guess.

## Built to grow (rules every reader and writer follows)

* **Unknown fields are kept, never an error.** A reader keeps the whole file
  (`Report.raw`) and uses the fields it knows. A newer device can add fields
  and older apps still read it.
* **`v` only goes up for breaking changes.** Adding fields never bumps it.
  Readers accept any `v` and read what they recognise.
* **Every value has a path.** `battery.pct`, `net.type`, `peers.<id>.tcp`,
  `readings.<key>` (extra readings are addressed by their `key`, and
  `readings.<key>.unit` gives the unit). `Report.field(path)` /
  `Report.number(path)` pull any of them out, `Report.flatten()` lists them all,
  and `seriesOf(historyLines, path)` turns any numeric history key into a chart.
  The device page has an "All fields" view with a filter.
* **New kinds of data go in `readings`** first (`{key, value, label, unit, group}`,
  keys dotted like `temp.cpu` or `svc.syncthing`). The app shows them grouped,
  and numeric ones get a history chart, without an app change.
* **Bad values are skipped one by one.** A wrong type in one field doesn't
  discard the rest of the file.

A report written at the live rate has `"next": 10` (or 15 on Android) and
`"watch": ["<name of the device looking>", ...]`.

## History

Detail line: `{"t":…, "b":battery%, "c":charging 0/1, "s":screen on 0/1, "cpu":%, "mem":%, "disk":%, "rx":B/s, "tx":B/s, "p":{peer id: reachable 0/1}, "w": 1 while the app is open on some device, "nt": network type (1 Wi-Fi, 2 mobile, 3 wired, 0 none), <numeric readings by key>}`

Summary line (hourly and daily): `{"t": start, "n": readings, "<path>": [min, avg, max], ...}`
for every numeric value, nested ones flattened (`"p.<peer id>"`).

How it stays small:
* Readings go to a local, unsynced spool first and move into the hour's detail
  file every 15 minutes, so Syncthing sees a few small changes an hour, never a
  growing file rewritten every minute. An hour file stays around 10-15 KB.
* Ended hours and days are summarised by the device that owns them.
* Each device deletes its own old files by the limits in `settings.json`
  (shown and editable under Setup > History), then enforces the size cap
  oldest-detail-first. Defaults: every reading 7 days, hourly 1 year, daily 5 years, 50 MB.
* File names use the **writing device's local time** (a server in Docker is
  UTC unless it mounts the host's `/etc/localtime`). Readers therefore look at
  every name the period could have on any clock (UTC-12 to UTC+14) and keep
  lines by `t`: at most about 53 hour names for the 24 h view (most don't
  exist), the hourly file(s) for 7 days, the daily file(s) for a year, so
  reading cost doesn't grow with history. Use `readHistoryRange`,
  `readDetail`, `readHourly`; never build the names from your own clock.

## Hierarchy: `node`, attached things and `params.json`

Every `now.json` (2.5.0 and later) declares its place in a `node` block.
The map and the app draw the hierarchy from these declarations only; nothing
is guessed.

```json
"node": {
  "id": "de5c70a1fa00",            // same as the file's id
  "type": "device",                 // device | ups | audio-interface | ...
  "parent": null,                   // id of what it hangs off, null at the top
  "children": ["usb-0764-0601-cxxlv2004567"],
  "links": [{"to": "usb-0764-0601-cxxlv2004567", "via": "power", "dir": "in", "detail": "mains or battery power"}]
}
```

* `via` is one of usb, power, network, audio, thunderbolt, serial, bluetooth,
  dual-boot (two systems of one machine), docker (a Compose project on its host).
* `dir` is in, out or both, seen from the file that declares it.
* Network reachability stays in `peers` (measured); `links` holds physical
  connections.

Things plugged into a device are written by that device to
`devices/<host>/things/<thing id>/now.json`. Their `kind` is `thing`, they
carry `connected: true|false`, and they keep their own `history/`. A thing's
id is stable across reboots and across both systems of a dual-boot machine:
`usb-<vendor>-<product>-<serial>` (or the port when there is no serial). When
two systems wrote the same thing, the newer file wins. An unplugged thing is
rewritten once as `connected: false` and stays in the hierarchy.

Every reading may carry `src` (measured, declared, estimated or unknown) and a
`note`. `value` may be null only when `src` is unknown, and the note then says
why (for example "USB ports do not measure current").

**Unavailable is never zero.** A reading that can't be had is written as
`value: null, src: "unknown"` with a `note`; a `0` is always a real zero
that was measured or declared. Readers must not turn null into 0 (or a bar at
0 %), and history lines simply leave unknown keys out. Sources that use 0 to
mean "don't know" are translated at the collector: UPower's 0 time to empty
and its 0 % while the state is unknown become unknown.

A reading may also carry `from`, the path it came through, where a part can
be read more than one way (today a UPS): `upower` (UPower on this machine),
`upower-export` (the host's UPower, through its exported file, in Docker),
`hid` (the device itself over USB HID), `nut`, or `sysfs`. Missing means the
device's usual path. Readings from different paths can sit side by side in
one thing (UPower's charge next to HID's load).

Software that controls a thing may write `params.json` next to its
`now.json` (any flat JSON object under 1 MB). The app shows it under "Its
settings". The CueMix rebuild is meant to use this.

Checks: the app reports under Setup > Folder health any file whose id does not
match its folder, a thing without a parent, a parent or child that does not
exist, a parent that does not list its child, a link to a missing id, or an
unknown via or dir.

Linux reads, with no vendor software: USB from `/sys/bus/usb/devices`; a UPS
through UPower first (`upower -d` natively, or in Docker the file the host's
`packaging/linux/upower-export.sh` writes, mounted read-only at
`/host/upower`), with USB HID (`/dev/hidrawN`, made readable by one udev rule)
adding load and the beeper and standing in when UPower can't be reached, and a
NUT server only if one happens to run; audio interfaces from `/proc/asound`
and `amixer`. Only UPower devices of kind `ups` are used: never a laptop's
own battery, a mouse, keyboard or the combined DisplayDevice. Each is matched
to its USB device by serial, then by USB port (following UPower's `hiddevN`
in sysfs), then by maker and model, then as the only UPS on both sides.

## Dual-boot twins

Two systems on one physical machine (wc-alpha / wc-desktop, Wilsons-Laptop /
wc-laptop-f) are two devices with two ids, two folders and the same `machine`
key (the lowest burned-in wired or Wi-Fi MAC; Android has none). Each computer
declares `{"to": <twin id>, "via": "dual-boot", "dir": "both"}` in its
`node.links`. Only one runs at a time, so the twin with the older `t` is not
booted: core `assess()` gives it `Level.inactive` ("This machine is running X
right now"), not a fault, and peers do not probe it. The UI should draw twins
as one machine with the running system on top.

## Things written today

| `node.type` | Written by | Parent | Readings (all `src`-marked) |
|---|---|---|---|
| `ups` | Linux collector: UPower (natively, or the host's exported file), plus USB HID for what UPower lacks; USB HID alone, else NUT, when UPower can't be reached | host device | `ups.status` (`mains`/`battery`/`battery, low`), `ups.charge` %, `ups.runtime` min (estimated), `ups.load` %, `ups.alarm` (`on`/`off`/`quiet until the next event`), `ups.hostAction` (declared, e.g. `host powers off at 20 %`), `ups.maker`, `ups.model`, `ups.serial` (only when it has one), `ups.identity`, `ups.source`, plus the USB set; UPS readings carry `from` |
| `audio-interface` | Linux collector | host device | `audio.card`, `audio.<stream>.state/rate/channels/format/buffer/period`, `audio.xruns` (unknown), `mixer.<name>` %, plus the USB set |
| `disk` (2.7.1) | Linux collector, from the host's SMART export (`packaging/linux/smart-export.sh`: `/host/smart/smart-<dev>.json` in Docker, else `/var/lib/monitor-app/smart` or `MONITOR_SMART_DIR`) | host device; link `via: sata` or `pcie` | `disk.health` (`passed`/`FAILING` (fault)/`asleep`), `disk.temp` °C (warn from 60), `disk.hours`, `disk.wear` % of rated endurance used (NVMe `percentage_used`, SATA SSD attribute 177/231/233; warn from 90), `disk.realloc`, `disk.pending`, `disk.uncorrectable` (fault above 0), `disk.mediaErrors`, `disk.kind`, `disk.size` GB, `disk.serial`, `disk.device`. Id `disk-<model>-<serial>`, so both systems of a dual-boot machine write the same disk. An export with `error`, or older than 75 min, makes the readings unknown with that reason |
| `compose-project` | Linux collector with the Docker proxy | host device; `children` = its containers; link `via: docker` | `cp.running` ("3 of 4"), `cp.problems` (only when something needs a look) |
| `container` | same | its compose-project | `ct.state`, `ct.status`, `ct.health`, `ct.cpu` % (average since the previous scan, about a minute; `unknown` on the first scan), `ct.mem` MB, `ct.image`, `ct.name`, `ct.url` (group Interface, the link to open: a `monitor.url` label, else the first published port that answers HTTP), `ct.http` (HTTP status of one HEAD to that page each minute, or `no answer`; `warn` at 5xx or no answer) and `ct.httpMs` (its answer time). A stopped container that served a page earlier gets `ct.state` `warn` with note `was serving <url>`. A Pi-hole container also gets group Pi-hole: `ph.queries`, `ph.blocked` (today), `ph.blockedPct` %, `ph.domains`, `ph.gravityAge` (days since blocklists updated, `warn` over 14), or `ph.api` saying why there are no numbers (`needs its password`: give the collector `MONITOR_PIHOLE_PASSWORD` or `MONITOR_PIHOLE_PASSWORD_FILE`, an app password from Pi-hole's settings) |

`ups.source` says in words which paths were used ("UPower 1.91.5 on the host
(exported file), plus USB HID for load and alarm"); each UPS reading's `from`
says the same per value. UPower doesn't report the load or the beeper, so
without USB HID `ups.load` is unknown (the note says why) and no `ups.alarm`
or alarm control is written. `ups.hostAction` is what the HOST does when the
battery runs low (`host powers off at 20 % (low at 35 %, critical at 25 %)`),
read from UPower's critical action and its effective policy: `UPower.conf`,
then `UPower.conf.d/*.conf` in name order, the last file to set a key winning,
only keys in the `[UPower]` group; its note names the file that set it.
Monitor App only shows it and never changes it; shutdown stays the host's.
In Docker, an export that says UPower did not answer, or is over 3 minutes
old, makes the UPS readings unknown with that reason, never old numbers. `ups.identity` says what the thing id rests on
(`USB 0764:0601 on port 1-5 (it has no serial number)`) and how UPower's
device was matched. With no serial the id rests on the USB port, which both
systems of a dual-boot machine see alike (verified on wc-alpha / wc-desktop:
both write `usb-0764-0601-port15`); moving the UPS to another port gives it a
new id.

USB set: `usb.speed` Mbit/s, `usb.version`, `usb.port`, `usb.maxPower` mA
(declared), `usb.current` and `usb.errors` (always unknown, with a note),
`usb.connectedMin`, `usb.reconnects`, `usb.serial`, `usb.id`.
UPS and audio things link to the host `via: usb` (a UPS also `via: power`,
`dir: out`). A container that disappears is rewritten once with
`connected: false`. Windows and Android write no things yet.

## Controls (change a setting from any device)

A device or thing that offers a change declares it in its own `now.json`:

```json
"controls": [{"key": "ups.alarm", "label": "Alarm", "options": ["on", "off", "quiet"],
              "value": "on", "note": "...", "confirm": "what to say before sending"}]
```

One option means an action (a button); several mean a choice. Declared today:
`ups.alarm` on a UPS thing (only when the UPS reports the setting), and
`update` (one option, `value` = installed version) on Windows (installs the
newest release silently) and Android (posts a notification; Android installs
only with a tap). Linux and Docker declare no `update`: they update by hand or
by their 15-minute timer.

To ask, a device writes into **its own** folder
`devices/<asker>/requests/<id>.json`:
`{"id", "from", "fromName", "host", "target", "key", "value", "t"}`
(`host` = the device that applies it, `target` = that device or one of its
things, `id` = 24 random hex characters). The host applies each request at
most once and only within 10 minutes of `t` (either way). Only keys it can
apply are done (`ups.alarm` on Linux, `update` on Windows and Android); anything else is
answered `"ok": false`. It logs "control key=value for target, asked by fromName: message", and
answers in `devices/<host>/results/<id>.json`: `{"id", "ok", "message", "value"?, "t"}`.
No answer after 10 minutes means it lapsed (host off or not synced). Both
folders are pruned after a day. In Dart: `sendRequest`, `myRequests`,
`resultOf` (the app side) and `requestsFor`, `handled`, `writeResult`,
`pruneControls` (the collector side), in `control.dart`.

## Patterns

What a device's history shows, in words, worked out from the history files
(core `patterns.dart`), so any device can show any other device's patterns:

* Battery: drain per hour with the screen on and off (or on battery), charge
  per hour, and how long a full charge would last at that rate (estimated).
  Only readings at most 20 minutes apart under the same condition count; a
  battery held at 100 % "not charging" is a full one on mains, not drain.
* CPU: the busiest and quietest part of the day (night, morning, afternoon,
  evening, local time), or "about N % all day".
* Memory and CPU temperature: the usual level (median of hourly averages)
  and the highest seen.
* Network: data down and up per day.
* Connections: how often it reached each other device, counting only hours
  that device was itself reporting (one switched off is not a connection
  problem).
* UPS (a `ups` thing, written next to its own `now.json` in
  `things/<id>/patterns.json` with its own `history/patterns/`): power cuts
  ridden through in the last 7 days, with minutes on battery and the longest
  (`ups.cuts`, or "No power cuts"); the usual and highest load
  (`ups.load.usual`); and the runtime the UPS expects when full on mains
  (`ups.runtime.full`, estimated: falling over months is the battery wearing
  out). Cuts are counted from `ups.onBattery` (1 on battery, 0 on mains),
  which a UPS thing's history lines carry from 2.6.7.

* When and how (computers, from the hourly file, 2.12+): `on.hours`, when
  the device is usually on ("Usually on from 08:00 to 23:00", "On around the
  clock"; value = usual hours a day), from a week of hourly lines, an hour
  counting when it was on in it on 60 % of days; `cpu.weekend`, CPU on
  weekdays against weekends, only with two of each and a real difference
  (value = weekend minus weekday).

Each pattern says how many hours of history it rests on, and nothing resting
on under an hour (six for daily shapes) is shown. Every device (computers in
core `patterns.dart`, phones and tablets in `Patterns.kt`, same rules) keeps
the result in `devices/<id>/patterns.json` (rewritten every 6 hours):

```json
{"v": 1, "t": 1795740000, "patterns": [
  {"key": "battery.drain.off", "group": "Battery", "text": "Drains 4.1 %/h with the screen off (over 4.9 h)",
   "value": 4.1, "unit": "%/h", "hours": 4.9}]}
```

At the same time it writes today's line of `history/patterns/YYYY.jsonl`:
`{"t": local day start, "<pattern key>": value, ...}` (one line per day, the
day's last run wins). It is kept for good (a few KB a year), not pruned
with the daily summaries, and goes last under the size cap: once the detail,
hourly and daily files age out, the learned patterns are what is left of a
device's history. Read the current file with `readPatterns(dir)` -> `PatternsFile`
(`time`, `patterns`: `Pattern` with `key`, `group`, `text`, `value`, `unit`,
`hours`, `estimated`), exactly as the device published it. Read it with `readPatternHistory(deviceDir, now)`;
`seriesOf(lines, "battery.drain.off")` charts one pattern over months.


## Events (`devices/<id>/events/YYYY-MM.jsonl`)

What happened, once, on the device that saw it. One line each, UTC months,
deleted with the hourly history limit (`hourlyDays`).

```json
{"t": 1795788000, "type": "power.battery", "subject": "usb-0764-0601-port15", "name": "UPS", "detail": "mains power lost"}
```

| type | written by | when |
|---|---|---|
| `peer.offline` / `peer.online` | computers | another device's reports went stale / fresh, as this device sees them (not in the first 5 minutes after start or after this machine slept) |
| `power.battery` / `power.mains` | the computer reading the UPS | `ups.status` changed |
| `container.stopped` / `container.started` / `container.unhealthy` | Docker hosts | `ct.state` left or reached `running`; `ct.health` became `unhealthy` |
| `thing.plugged` / `thing.unplugged` | computers | an attached thing appeared or went |
| `app.updated` | every device | the collector or app came back on a new version (`detail`: "old -> new") |
| `control.applied` | every device | a request from another device was applied |
| `tailscale.down` / `tailscale.reconnected` | Android | this device lost its Tailscale address and the app sent Tailscale "connect" / the address came back after that (`detail`: attempts, seconds down) |

`readEvents(root, from, to, {device})` reads them all, oldest first, each
with the `device` that wrote it.

## Rules (`rules/<id>.json`)

One file per rule, so two devices never edit the same file. A rule says
when something should happen, about which devices or things, and what to do.

```json
{"v": 1, "id": "laptop-offline", "name": "Laptop offline 10 min",
 "enabled": true,
 "when": {"type": "offline", "for": 600},
 "scope": {"devices": ["301230114386"]},
 "then": [{"type": "notify"}, {"type": "annotate"}],
 "cooldown": 3600}
```

- `id`: lower-case letters, digits, `-`, `_`, `.` (at most 64), and the
  file name must be `<id>.json`.
- `when.type`:
  - `value`: `path` (e.g. `battery.pct`, `readings.ups.charge`), `op`
    (`<` `<=` `>` `>=` `==` `!=`), `value` (number, text or true/false; the
    ordering ops need a number), optional `for` (seconds it must hold).
  - `logic` (T404): `expr` is a comparison (`type: value` with `path`, `op` and a typed `value`) or a group (`type: and`, `or` or `not` with a nonempty `children` array). NOT has exactly one input. The expression permits 64 nodes and eight levels including its root. All comparisons read the same report. Only the outer trigger has a hold time. Missing, unknown and mismatched values propagate as unknown unless a false AND input or true OR input resolves the group. Only true fires. Stale and disconnected sources do not qualify. Evaluators without logic support reject these rules. Ordered actions issue requests without waiting for results.
  Example: `{"type":"logic","for":60,"expr":{"type":"and","children":[{"type":"value","path":"cpu.pct","op":">","value":85},{"type":"value","path":"battery.charging","op":"==","value":false}]}}`
  - `event`: `event` is an event type (`peer.offline`) or a prefix ending
    in `*` (`container.*`).
  - `unusual`: any `unusual.*` reading appears.
  - `offline`: the device's reports stop for `for` seconds (default 600).
    Judged only by a computer that has itself been running and hearing from
    others for those `for` seconds: a computer back from sleep or cut off
    waits rather than reading its old copies of the others as offline.
- `scope` (optional; missing or empty means everything): `devices` (ids),
  `things` (ids), `types` (`android`, `windows`, `linux`, `thing:<kind>`).
- `then` (at least one): `notify` (optional `text`, else the reason;
  optional `on`, the device ids that show it, else every device), `annotate` (a note on
  the history at that moment), `control` (`host`, `target`, `key`, `value`:
  the same request a device could send, still subject to `controls.allow`).
- `cooldown`: seconds before the same rule fires again for the same subject
  (default 3600). `enabled`: false keeps the file but stops it.
- `quietUntil` (optional, unix seconds, 2.12+): notifications held until
  then. The rule still fires and is recorded (`did`: `quiet until HH:MMZ`),
  but nobody is told. Set to an hour and lifted from a thing's readout in
  the room (ALERTS: ON / OFF, QUIET 1 H); older versions keep the key.
- Unknown keys are kept when the file is rewritten.

A file that is not valid never runs. `RuleSet.load(folder)` returns the
valid rules and, per file name, the problems in plain sentences
("\"when.op\" < needs a number"), so an editor can show them. Writers use
`RuleSet.save`, which validates and writes atomically.

**Who runs a rule (2.6.9+).** A computer judges value, event and unusual
rules about itself and the things it hosts. Offline rules, and rules about
phones, are judged by one computer: the lowest id among the fresh computers
on 2.6.9 or newer, which every computer works out the same way from the
files. A condition fires once per episode (after holding `for` seconds;
again only after it stopped holding and `cooldown` passed). Offline never
fires for one system of a dual-boot machine while the other runs, and no
rule runs in the first 5 minutes after a start or a sleep. Events of type
`rule.*` never trigger rules.

**What fired: `rules/<id>/fired/<evaluator>.jsonl`**, one line per firing,
written only by the evaluator named in the file name (at most 256 KB; the
older half is dropped):

```json
{"t": 1764252000, "rule": "laptop-offline", "subject": "301230114386",
 "since": 1764251400, "why": "Wilsons-Laptop: no report for 10 min (last 13:50Z)",
 "did": ["notify", "annotate"], "notify": "Laptop offline 10 min: ...", "by": "ebad35097c54"}
```

`since` is when the episode began; a firing whose `since` is already in any
evaluator's file is not repeated, so a hand-over between evaluators can't
fire twice. `annotate` adds a `rule.fired` event (subject, name = rule name,
detail = why) to the evaluator's events. `control` sends an ordinary request
from the evaluator. `notify` is recorded here with the rule's `name` and `on`.

**Notifications (2.6.9+).** Every device reads the firing files and shows
each new firing meant for it once (title = rule name, text = `notify`):
Windows as a toast, a Linux desktop through its notification service,
Android as a notification. A firing that reaches a device over an hour
late is skipped; at most three show at once, then a count. Servers
without a desktop show nothing.

**Default rules (2.6.9+).** The computer that judges rules for others
writes these once per folder, all with `enabled: false`: `device-offline`
(30 min), `ups-on-battery` (`power.battery` event), `disk-over-90`
(`disk.pct`, 10 min), `container-unhealthy`, `dns-failing`
(`readings.net.dns` is "no answer" for 5 min) and `syncthing-stuck`. Which
ones were written is kept in `rules/.defaults-written.json`, so a default
someone changed or deleted is never put back. `disk.pct` and `mem.pct` are
worked out from `used` and `total` for any rule.

**Phone switches.** A phone's "Notify me on this phone" switch for a device
is kept as two rules notifying only that phone:
`phone-<phone>-offline-<device>.json` (no report for 30 min) and
`phone-<phone>-stuck-<device>.json` (`readings.st.problems` not empty for
15 min). Switching off sets `enabled` false. Until a 2.6.9+ computer is
running to judge rules, the phone keeps checking these itself.

## Model: things you own, plan or observe (`model/`)

Telemetry (`devices/`) says what a device measures; the model says what
things *are*: the UPS you own, the rack you are planning, the cable you
still need. Any device may write it, so it has its own rules.

```
model/items/<id>/item.json              the item now
model/items/<id>/history/<device>.jsonl every version, appended only by that device
model/rooms/<id>/room.json              a room and what stands in it (see "Rooms")
model/shapes/<id>/shape.json            what a thing looks like (see "Shapes")
shapes/inbox/                           shape files, sets and spec lists to take in
```

```json
{"v": 1, "id": "ups-1", "type": "ups", "name": "CyberPower OR500",
 "state": "owned", "parent": "rack-1",
 "props": {"height": {"value": 1, "unit": "U", "src": "declared"},
           "load": {"value": 13, "unit": "%", "src": "measured"}},
 "ports": [{"id": "out1", "kind": "nema-5-15", "dir": "out"}],
 "links": [{"to": "desktop-1", "port": "out1", "via": "power"}],
 "observes": "usb-0764-0601-port15",
 "rev": 3, "by": "301230114386", "t": 1795788000.123}
```

* `id`: lowercase letters, digits, `-`, `_`, `.`; at most 64; never starts
  with a dot. Readers refuse anything else.
* `state`: `proposed`, `owned`, `installed` or `retired`. Items are never
  deleted, only retired.
* `props`: every value carries `src` (`measured`, `declared`, `estimated`,
  `unknown`) and optionally `unit`.
* `observes`: the device or thing id in `devices/` whose telemetry this item is.
* `match` (items made from what was seen): the object's lasting identity,
  `usb:<vid:pid>:<serial>` (else `usb:<vid:pid>@<host>:<port>`),
  `machine:<machine key>`, `device:<id>` or `thing:<id>`. When the
  telemetry id changes (a UPS without a serial moved to another port), the
  item is offered a relink, not a duplicate.
* `alsoObserves`: the other systems of a dual-boot machine.
* `suggestLinks(reports, things, items, now)` lists devices (one per
  machine) and things not yet in the model; `acceptLink(store, s)` makes an
  `owned` item under its host's item, or relinks. `tool/suggest.dart`
  prints them for a folder.
* `rev`, `by`, `t`: revision, the device that wrote it, when (Unix seconds).
* Unknown keys are kept on every edit.
* Written to `.syncthing.item.json.tmp` and renamed.
* Two devices writing at once leave `item.sync-conflict-*.json`. Readers take
  the newest `t` (then `rev`, then `by`) of all copies. Computers'
  collectors resolve copies every 6 hours: the newest becomes `item.json`,
  each loser is noted in history (`"conflictLoser": true`) and the copy is
  deleted. Folder health lists copies until then.
* `ModelStore(root, deviceId)`: `list()`, `get(id)`, `put(item)`,
  `retire(id)`, `history(id)`, `asOf(t)`, `conflicts()`, `resolveConflicts()`.

## Projects and assemblies (`model/projects/`)

Same versioning, history, conflict and time-travel rules as items
(`model/projects/<id>/project.json`, `history/<device>.jsonl`).

```json
{"v": 1, "id": "studio-rack", "name": "Studio rack", "goal": "...",
 "state": "draft", "items": ["ups-1"],
 "tasks": [{"id": "t1", "text": "Measure the desk depth", "done": false}],
 "assemblies": [{"id": "rack", "name": "Rack", "type": "rack", "units": 12,
   "depth": {"value": 450, "unit": "mm", "src": "declared"},
   "maxWeight": {"value": 40, "unit": "kg", "src": "declared"},
   "placements": [{"id": "p1", "name": "UPS", "thing": "usb-0764-0601-port15",
     "u": [1, 2], "face": "front", "depth": {"value": 14, "unit": "in", "src": "declared"},
     "weight": {"value": 6, "unit": "kg", "src": "declared"}}]}],
 "rev": 1, "by": "301230114386", "t": 1795788000.5}
```

* `state`: `draft`, `active`, `done`, `archived` (never deleted).
* A placement points at a model `item`, a live `thing`/device id, or neither
  (a planned part with only a name). `u`: `[bottom, top]` rack units, or
  `null` while not placed. `height`: rack units it takes, kept while it is
  not placed (a 2U amplifier with no position yet); `check()` flags a
  placement whose `u` range doesn't match it. `face`: `front` or `rear`; `fullDepth: true`
  blocks both faces.
* Quantities are `{"value", "unit", "src"}`. Units understood: mm, cm, m,
  in, ft; g, kg, lb, oz; mW, W, kW. Others are kept but not added up.
* `Assembly.check()`: overlaps (same face), outside the rack, deeper than
  the rack, over the weight or power limit, as sentences; weight and power
  totals with how many parts had a value (`Total.known` of `count`); free units.
* `ProjectStore(root, deviceId)`: `list()`, `get`, `put`, `archive`,
  `history`, `asOf`, `conflicts()`, `resolveConflicts()`.

## Rooms (`model/rooms/<id>/room.json`)

The room view (Wilson 2026-12-01) draws a real room in 2.5D pixel art and
glides between the room, one object and one rack unit or screen. The room
is a file like any other model record: same versioning, history, conflict
and time-travel rules as items (`RoomStore(root, deviceId)`: `list()`,
`get`, `put`, `archive`, `history`, `asOf`, `conflicts()`,
`resolveConflicts()`). Rooms are archived, never deleted.

```json
{"v": 1, "id": "room", "name": "My room", "state": "active",
 "size": [3600, 3600, 2500],
 "finish": {"floor": "planks-oak", "left": "brick", "right": "acoustic-foam"},
 "objects": [
   {"id": "desk", "kind": "corner-desk", "name": "Desk", "at": [800, 800], "size": [1600, 1600, 740], "arm": 700},
   {"id": "rack-left", "kind": "rack", "name": "Left rack", "at": [2050, 320], "size": [600, 600, 640], "units": 12,
    "slots": [{"u": [1, 1], "name": "CPS UPS OR500", "observes": "usb-0764-0601-port15"},
              {"u": [2, 2], "name": "MOTU 828", "observes": "usb-07fd-000e-828e032865", "panel": "motu-828"}]},
   {"id": "alpha", "kind": "tower", "name": "alpha", "at": [1300, 300], "size": [210, 450, 460],
    "observes": "d8fea3c0a082", "alsoObserves": ["fa2c89ad107d"]},
   {"id": "alpha-screen-1", "kind": "monitor", "name": "alpha screen", "at": [650, 260], "size": [610, 180, 420],
    "rot": 20, "on": "desk", "shows": "d8fea3c0a082", "guess": true}
 ],
 "rev": 3, "by": "301230114386", "t": 1796149000.5}
```

* **Coordinates** are millimetres from the corner the room view looks
  into: `a` along the left wall, `b` along the right wall, `z` up. `size`
  is the left wall's length, the right wall's length and the ceiling. The
  other two sides are open, so nothing hides behind a wall.
* **Cables** come from two places (`roomCables`). Reported ones are drawn
  from the device files' `node.links`, so the room shows what the computers
  report: usb, power, audio, network, thunderbolt, serial, between two
  things that are both in the room, once per pair of ends (both systems of
  a dual-boot machine declare the same UPS cable). Not drawn: dual-boot,
  docker, sata, pcie, bluetooth. Declared ones are the room's own
  `cables[]`, for things nothing reports (a bass into a pedal):
  `{"id", "from": {"object", "port"}, "to": {...}, "via", "length",
  "lengthSrc": "nominal|measured|estimated", "item", "clips": [[a, b, z]],
  "diameter"}` (`plugCable`, `unplugCable`, `roomCableDecls`). `item` is
  the Inventory record (`model/items/`, type `cable`, one `a` and one `b`
  end) the cable is: its length comes from the record (mm, cm, m, in, ft),
  and one record is plugged in at most one place (`ownedCablesBetween`,
  `cableDeclFor`, `cablesInUse`). Every cable
  starts at its ports (a shape's `ports`, else the back of the object),
  leaves each plug straight out, and settles under gravity around and over
  what is in the room (`settleCable`, same boxes as drawing and picking);
  `clips` pin it where you route it. A cable with no length gets its
  floor route plus 20% (`estimated`, never called too short); one too short for its route keeps its plugs and
  says so (`route.tooShort`, `shortBy`) and is drawn red. Cables are solid
  tubes in the room's depth buffer, drawn while editing; status stays on
  the objects. Faint when an end says `connected: false`.
* `finish`: the floor's and each wall's look. Floors: `planks-oak`,
  `planks-dark`, `tiles-grey`, `checker`, `carpet-blue`, `carpet-grey`,
  `concrete`; walls: `paint-grey`, `paint-warm`, `paint-blue`, `brick`,
  `wood-panels`, `acoustic-foam`, `stripes` (`floorFinishes`,
  `wallFinishes`). An unknown id is kept and drawn as the default
  (`planks-oak`, `paint-grey`).
* An object's `at` is the centre of its footprint `[a, b]` (or
  `[a, b, z]`, z above the floor or above what it stands `on`); `size` is
  `[width across its front, depth, height]`. `rot` is the way its front
  faces in degrees: 0 out from the left wall (its back against it), 90 out
  from the right wall, 45 out of the corner, 180 and 270 toward the walls.
* `kind`: `rack`, `desk`, `corner-desk` (an L along its back and its right
  side; in the corner with rot 0 it follows both walls; its arms are 700 of
  1600 mm, stretched with its size; an `arm` key from 2.x files is kept
  but no longer read), `shelf`, `table`, `monitor`, `tower`,
  `laptop`, `phone`, `tablet`, `speaker`, `box`, `door`, `window` (on the
  wall it touches), or any word a shape uses (`nas`, `switch` ...). Racks
  get slots and monitors a screen to walk up to whatever their shape; a
  kind with no shape of its name is drawn as a box.
* `shape`: the shape file it is drawn with (see "Shapes"), stretched to
  its `size`. Without it, the shape named like its `kind`.
* `layout` (on the room): `corner` (default, two walls) or `open` (a floor
  only: a project space). Every space is its own room file.
* `place` (on the room): where the space is, `home` by default. Wilson
  2026-12-01: his home now, his dorm later. A new place is only new room
  files with `"place": "dorm"`; no app update is needed. A device belongs
  to the place whose room holds it, and moves by being placed there.
* Things that stand for software (Wilson 2026-12-01: "imaginative, not
  just text on a screen"), as shapes like any other: a `poster`
  (`observes` a computer: its containers drawn as stacked shipping
  containers, lit running, dark stopped, red failing) and a
  `file-cabinet` (`observes` a container, by default the FileBrowser
  Quantum one, "the quantum files": its drawers lit while it runs, its top
  drawer out while it is busy). The look is the `poster` and `drawers`
  decorations; which computer or container is data in the room file.
* `on`: the object it stands on (a monitor on the desk).
* Links to telemetry: `observes` (a device or thing id in `devices/`),
  `alsoObserves` (the other systems of a dual-boot machine), `shows` (a
  monitor: the device whose screen it is), `item` (a model item).
* Racks: `units` and `slots`, each `u: [bottom, top]` (U1 at the bottom),
  `name`, `observes`, `face` (`front` or `rear`) and the panel art to draw:
  `panel` (a name under `<root>/panels/`) or `product` (uses
  `model/products/<id>/panel/`). A slot with neither is drawn as a plain
  faceplate with its name, a status LED and one live number.
* `guess: true`: placed automatically from the device files, not measured.
  Shown hatched on the floor plan; cleared when someone moves or edits it.
* Unknown keys are kept on every edit (on the room, its objects and slots).
  Bad objects or slots (an id that is not a model id, a size of 0) are
  skipped when read, never fatal. A write with two objects of one id is
  refused.
* `room.check()` lists in plain sentences: two objects with one id,
  something outside the room or taller than it, standing on something
  missing, things overlapping on the floor (things under desks and tables
  are fine), rack slots above the rack's top or sharing a unit on one face.

**Starter room.** With no room saved, the app shows `starterRoom(reports,
things, panels:)`, laid out like Wilson's room: a corner desk in the corner,
a rack on the left wall and one on the right. One object per physical
machine (dual-boot systems share it). The machine a UPS is plugged into is
the main computer: a tower under the desk and two monitors on it showing
it; its UPS and audio interfaces go in the left rack; other Docker or
headless Linux machines go in the right rack (2U each); laptops, phones and
tablets lie on the desk. A slot whose name matches a drawn panel's name
gets it (`panelFor`: a model number in common, or two words). Everything is
a guess; nothing is written until the person keeps or edits it.

**Moving things** like a room-decorating game: `floorDelta(cam, dx, dy)`
turns a drag on screen into a move along the floor from any camera angle;
`settle(room, o)` on drop backs a thing onto a wall it is within 150 mm of
(facing out of it), puts a corner desk near both walls into the corner,
keeps everything inside the room and rounds to 10 mm. `pickSurface` says
whether a tap landed on the floor or a wall (to change its finish).

**Geometry** (`package:monitor_core`, no drawing): `RoomCamera` (target,
yaw, pitch, zoom; `project`, `lerp` the short way round),
`roomViewpoint` (into the corner; `whole: true` for the floor plan),
`objectViewpoint` (racks and monitors straight on at pitch 0, so panels
are upright rectangles), `slotViewpoint`, `screenViewpoint`, `crispZoom`
(panel pixels on whole device pixels), `boxesOf`, `sceneOrder` (drawing
order), `pick` and `pickSlot` (what is under a tap), `slotQuad`,
`PanelInfo.read(dir)` (size and the LEDs and screens to light),
`panelDirFor(root, slot)`.

## Library: connectors and signals (`model/library/*.json`)

The built-in library is in the code (`Library.builtIn`), so the phone
loads it instantly: 86 connector shapes and 110 signals in the families
usb, display, network, power, audio, eurorack, storage, rf and control. It
comes from the old app's planning catalogue, with pinouts and limits added.
It keeps four things apart:

- **shape** (`connectors[]`): `fit` says what mates (a plug goes into a
  receptacle with the same `fit`, or one listed in the receptacle's
  `alsoMates`); `genders`; `pins` when the standard fixes them.
- **signals the shape may carry** (`signals`): never a promise. A USB-C
  shape guarantees USB 2 and 5 V; Thunderbolt or DisplayPort only when the
  port and the cable declare it.
- **signal** (`signals[]`): `kind` (data, video, audio, power, control),
  `direction` (`both` or `out-to-in`), `limits` from the standard (`gbps`,
  `v`, `vMin`, `a`, `w`, `dbu`, `impedanceOhm`, `polarity`, `m`).

Your own additions go in `model/library/<name>.json`:

```json
{"signals": [{"id": "motu-avb", "label": "MOTU AVB", "family": "network", "kind": "audio"}],
 "connectors": [{"id": "motu-combo", "label": "Combo XLR/TRS", "family": "audio",
   "fit": "xlr3", "alsoMates": ["jack-635"], "signals": ["mic-level", "line-pro"]}]}
```

Ids follow the model id rule. A file may not replace a built-in id; a bad
file is listed in `Library.load(root).problems` and skipped.

### Checking a connection (`checkChain`)

`checkChain(from, links, to, {want})` checks a whole path, port to cable or
adapter to port, and returns a verdict for each layer:

- `physical`: every joint mates, by shape and gender;
- `protocol`: a data, video or control signal gets through every part, or
  the one asked for with `want`;
- `electrical`: the source's voltage, polarity and current suit the sink
  and the cable;
- `level`: audio leaving one end is a level the other end takes.

Each layer says `ok`, `fail` or `unknown`, and how sure it is:

- `verified`: both ends declare their signals;
- `estimated`: from what the shapes may carry;
- `unknown`.

Every verdict comes with its reasons in words. A `Port` declares its
connector, `dir` (`out`, `in` or `both`), `signals` and `power` (`v`,
`vMin`, `a`, `polarity`). A `Link` (a cable or adapter) declares the
connectors at its ends, `passes` (the signals it carries unchanged) or
`converts` (for an active adapter), and `maxA` / `maxGbps`.

### Physical constraints (`checkPhysical`)

`checkPhysical(assembly)` returns a list of findings. Each finding has a
`topic` (`fit`, `mount`, `power`, `heat` or `cable`), a `level` (`fail`,
`warn`, `ok` or `unknown`) and an `evidence`:

- `verified`: from declared or measured values;
- `estimated`: a rule of thumb was used, for example for heat in a closed
  box;
- `unknown`: the finding names the value that is missing.

All the fields below are optional, and older files stay valid.

**On the assembly:**

| Field | Meaning |
|---|---|
| `mount` | `19in`, `10in`, `eurorack` ... |
| `width`, `heightMm`, `depth` | Inside size, as Qty |
| `ventilation` | `open`, `vented` or `closed` |
| `cooling` | Heat it can remove, as a W Qty |
| `rearOpen`, `frontOpen`, `topOpen`, `sidesOpen` | Whether that side is open |
| `outlets` | List of `{id, v, polarity, ma, maxPower}` |
| `hp`, `psu` | Eurorack row width; `psu` is `{"+12": mA, "-12": mA, "+5": mA}` |
| `cables` | List of `{name, from, to, length, minBend}` |

**On a placement:**

| Field | Meaning |
|---|---|
| `mount` | Its mounting standard |
| `width`, `heightMm` | Its size, as Qty (depth is the usual `depth`) |
| `x`, `y` | Position on a flat surface |
| `clearance` | `{front, rear, top, sides}` |
| `airflow` | `front-to-back`, `back-to-front`, `side-to-side`, `bottom-to-top` or `passive` |
| `heat` | Heat it gives off; if missing, power × (1 − `efficiency`), else all of its power, both estimated |
| `outlet`, `v`, `polarity`, `ma` | Which outlet it uses and what it needs |
| `hp`, `row`, `ma` | Eurorack; here `ma` is `{"+12": ...}` |

### What's missing (`projectNeeds`)

A project can list `connections`:

```json
{"id": "net", "from": {"placement": "p-sw", "port": "p1"},
 "to": {"placement": "p-srv", "port": "eth0"}, "required": true,
 "want": "eth-1g", "via": [{"item": "<cable item id>"} | {"name": "USB-A cable", "a": "usb-a", "b": "usb-c", "passes": ["usb-2"]}]}
```

Each port is looked up in the placed item's `ports` (`id`, `kind` = a
library connector id, `dir`, `signals`, `power`, `gender`, `required`).
`projectNeeds(project, items)` returns:

- `lines`: the bill of materials. Each part is `owned` (an owned or
  installed item, or a live thing), `to-buy` (planned, or only proposed) or
  `missing`. A connection with no `via` needs a cable, named after the two
  shapes. A chain that doesn't physically mate needs an adapter.
- `connectionProblems`: the failing layers' reasons, from `checkChain`.
- `unconnected`: ports marked `required` that no connection uses.
- `physical`: failing or unknown findings from the assembly's own check and
  from `checkPhysical`, such as a power shortfall.
- `openTasks`: tasks that aren't done.

### One past moment (`systemAt`)

`systemAt(root, t)` returns three views of the same moment:

- `items` and `projects` as they were written at `t`;
- `live`, the device state at `t` (from `topologyAt`);
- `upAt(item)`, which joins the two through `observes` and `alsoObserves`.
  It says whether the item's device was up, or whether its thing was
  attached and on (a container: running).

### Location (Android, opt-in)

A phone whose owner switched location on writes the reading `loc`, for
example `"45.52,-122.68"`, with `src: measured`. It is the last position
Android already has, rounded to two decimals (about 1 km). The note gives
its age and accuracy. Switched off, which is the default, there is no
reading.

## Remote sessions (`model/remote.json`, reading `ssh.hostKeys`)

docs/REMOTE-SCREEN.md. Linux computers publish reading `ssh.hostKeys`: the
OpenSSH SHA256 fingerprints of `/etc/ssh/ssh_host_*_key.pub` (or
`/host/etc/ssh` in Docker when mounted read-only), comma separated, read
once an hour. Public keys only. `model/remote.json` (optional):
`{"targets": ["wc-alpha", "wc-beta", "wc-desktop"]}` (the names sessions
may open to; that list is the default), `"desktops": ["wc-desktop"]` (the
ones with a desktop to open; the default) and `"guacamole"` (its URL;
without it, `http://<wc-beta's ts.ip>:8085/guacamole/`; tailnet only). No keys, passwords, pins or session data are ever
written to the shared folder: they stay in each install's own state folder.

## Shapes (`model/shapes/<id>/shape.json`)

What a thing looks like in the room view, as data (Wilson 2026-12-01):
primitives sized in mm, palette colours, decorations on faces, snap points,
and where its sizes came from. Versioned like items (`ShapeStore`).
Authoring guide, bulk import from spec sheets and the local model:
docs/SHAPES.md.

```json
{"v": 1, "id": "synology-ds224plus", "name": "Synology DS224+", "kind": "nas",
 "size": [108, 232.2, 165], "basis": "spec",
 "sources": [{"url": "https://global.download.synology.com/...", "what": "dimensions", "seen": "2026-12-01"}],
 "maker": "Synology", "model": "DS224+",
 "palette": {"body": "grey.1", "front": "grey.2"},
 "parts": [
   {"id": "body",  "shape": "rbox",  "at": [0, -5, 0], "size": [108, 222.1, 165], "color": "body", "r": 3.8},
   {"id": "front", "shape": "panel", "at": [0, 111.1, 0], "size": [108, 10.1, 165], "color": "front", "faces": {"front": "bays"}}
 ],
 "snaps": [{"id": "top", "kind": "surface", "at": [0, -5, 165], "size": [108, 222.1]}]}
```

* Frame: x across the front, y back to front, z up, mm. `size` `[w, d, h]`
  holds every part (centred on x and y, from z 0); a part's `at` is the
  centre of its bottom.
* `parts[]`: `id` (one word), `shape` (`box`, `rbox` + `r`, `cylinder` +
  `sides` 6-24, `wedge` + `low` 0-1, `panel`), `at`, `size`, `rot`
  (degrees about z), `color` (palette name, `ramp.step` or `#rrggbb`,
  drawn as the nearest palette colour), `faces` (face -> decoration:
  `screen glass rack rack-rear tower led keys grille mesh vent cone ports
  bays knobs wood label` or `panel:<name>`). At most 64 parts.
* `snaps[]`: `surface` (stand here), `rack`, `wall`, `stack`.
* `ports[]`: where cables plug in. `id`, `kind` (`jack-635`, `xlr3`,
  `iec-c13`, `usb-c`, ... see the connector library), `at` (the socket's
  centre, inside `size`), `dir` (the way a plug leaves it), `label`
  (`shapePorts`, `portInRoom`).
* `x-pixel-profiles`, `x-pixel-rods`, `x-pixel-meshes`: solid geometry for
  a part (extruded outline, bent tube, closed triangle mesh), normalized to
  the part's box and checked with the shape (`ShapeSolids`).
* `basis`: `measured`, `spec` (needs a source with a `url`), `estimated`,
  `guess`. `sources[]`: `url`, `what`, `note`, `seen` (yyyy-mm-dd).
* `maker`, `model`, `product` (a product id), `tags`, `state` (`active`,
  `retired`); `x-` keys are free for tools; anything else is refused.
* `validateShape(json)` returns one sentence per problem; `ShapeDef.parse`
  refuses any file with one. Sets: `{"set", "name", "shapes": [...]}`.
  Spec lists (CSV): `id,name,template,w,d,h,maker,model,kind,color,url,
  seen,basis,note` (`shapesFromSpecs`).
* `shapes/inbox/`: files are taken in by the app (on opening the room) and
  the panel-inbox computer; problems go to `shapes/inbox/rejected/<file>`
  with `<file>.problems.txt`.

## Products (`model/products/<id>/product.json`)

A product is what can be bought. An item is the one you own or plan, and it
points at its product with `"product": "<id>"`. Products are versioned like
items: per-device history, and the newest version wins over a conflict
copy.

```json
{"v": 1, "id": "cps-or500", "name": "CyberPower OR500LCDRM1U", "maker": "CyberPower",
 "model": "OR500LCDRM1U", "state": "active",
 "specs": {"outputW": {"value": 300, "unit": "W", "src": "declared"}},
 "images": ["https://..."], "docs": [{"title": "User manual", "url": "https://..."}],
 "offers": [{"seller": "B", "price": 214.5, "currency": "USD", "inStock": true, "url": "https://...", "seen": 1764266400}]}
```

- `ProductStore(root, me)` provides `put`, `get`, `asOf`, `of(item)`,
  `link(items, item, productId)` and `resolveConflicts`. Computers resolve
  conflict copies every 6 h.
- `bestOffer()` returns the cheapest offer that is in stock or whose stock
  is unknown.
- A BOM line reaches its product through its item.

### Fetched offers (`model/products/<id>/offers.jsonl`, 2.7.1)

One computer fetches offers for every active product once a day: the one
named in `model/fetch.json` (`{"on": "<device id>"}`; no file = off). It uses
official shop APIs only, a second apart, and appends one line per offer:
`{"t", "source", "seller", "price", "currency", "url", "inStock", "title"}`.
Search words are the product's maker and model, or else its name. Shops
(Wilson, 2026-11-27: Amazon, eBay, Walmart):

- **eBay** (Browse API, new fixed-price US listings): needs an eBay developer
  app key, `ebay.clientId` and `ebay.secret` in that computer's own
  `keys.json` (next to its local settings), or `MONITOR_EBAY_CLIENT_ID` and
  `MONITOR_EBAY_SECRET` in its environment.
- **Amazon** (Product Advertising API) and **Walmart** (affiliate API): need
  keys from their programs; until then the log says so each day.

Once the file passes 256 KB, lines older than 30 days shrink to the cheapest
offer per shop per day, and lines older than a year are dropped.

**Price history and alerts (2.7.3, row 32).** `priceHistory(root, id)` gives
one point per fetch, oldest first: the cheapest in-stock offer (`best`,
`currency`, `seller`, `url`), how many offers are in stock and how many were
found. After each fetch the fetching computer writes events to its own
`devices/<id>/events/`, subject `product:<id>`, only on the crossing so a
rule fires once:

- `price.below`: the cheapest in-stock offer went under the product's
  `"watch": {"below": 300}` (an extra field on the product record);
- `price.instock`: last fetch found offers but none in stock, now some are;
- `price.changed`: the cheapest price moved by a cent or more.

A rule `{"when": {"type": "event", "event": "price.below"}}` (or
`price.instock`) turns these into notifications like any other event.

### Front photos (`model/products/<id>/front.jpg`, 2.7.3, row 31a)

For each active product with a maker and an exact model, the fetching
computer looks for a straight-on front view on the maker's own site, with no
manual step: pages the record names (`docs` urls), then the site's sitemaps
(from its robots.txt) for pages whose address names the model. robots.txt is
obeyed. Known makers: MOTU, CyberPower, APC, Ubiquiti, Netgear, TP-Link,
Focusrite, Behringer, Tripp Lite, Eaton; `model/photos.json`
`{"makers": {"<maker>": "<site>"}}` adds more. A model like `828 (2024)` is
model `828`, revision `2024` (or the product's `revision`).

The image is cropped to the chassis (the box that stands out from the
corners' background, ears included) and saved as `front.jpg` (at most 1600
px wide), with `front.json`:

```json
{"status": "confirmed", "maker": "MOTU", "model": "828", "revision": "2024",
 "page": "https://www.motu.com/...", "image": "https://www.motu.com/...png",
 "crop": [44, 78, 552, 52], "size": [640, 240], "ratio": 10.6,
 "reasons": ["828 (2024) named on the page; fits 1U"], "t": 1764295200, "by": "<device>"}
```

- `confirmed`: the page names the model as a whole word (an "828es" page
  is not an "828") and its revision, and, when the product has `rackUnits`,
  the crop's shape fits (19 in by 1.75 in per U, within 25 %).
- `review`: a photo was found but one of those failed; `reasons` say which.
  Show it only as unconfirmed.
- `none`: nothing usable; retried weekly.

Kept until the product's maker, model or revision changes.

### Panel art (`model/products/<id>/panel/`, pixel-art faceplates)

Every device front (or rear) is drawn in one shared pixel-art style, so a
rack of different makes reads as one picture. Made from a photo, a product
image or a schematic, by rebuilding it from its parts, not by filtering the
image: the chassis is redrawn flat in its own sampled colours (body, the big
plates and recesses, rack ears); every port, hole, jack, LED, button, knob,
bay and vent is a standard sprite of a standard size placed at its real
position; logos and screen pictures are cut from the image itself so the
lettering stays the maker's own.

It runs inside Monitor App, on its own, with no spec and no hand work. The
parts are found by what they look like against the chassis, light or dark:
round metal caps are knobs; round sockets are 1/4 in, combo/XLR, BNC or
(gold) RCA jacks; a dark 25 x 18 mm recess is a mains inlet; a raised
rectangle with a whole outline is a button (its lettering traced on top); a
big colourful rectangle, or a black window with something lit in it, is a
screen (its picture traced); dark openings on a light chassis are RJ45, SFP
and USB (USB and VGA only with a metal shell); lit dots are LEDs; ear holes
are the standard hole; the printed lettering left over is traced as it is.
Round parts are found by their outline (circle voting), on light or dark
gear, then told apart by what is inside: gold rim = RCA, small socket with a
pin = BNC, a cap = knob, three bright pins = XLR male, a ring of five small
pins = MIDI (DIN), a dark hole = 1/4 in, an XLR with a centre hole = combo.
Grilles of small holes or slots are vents; a 15-hole grille the size of a
VGA port is a VGA port. Three or more like grilles at a steady pitch are
drive bays: missing bays in the same row are filled in, and the coloured
latch side is kept.

The size comes from the picture too: full 19 in (482.6 mm with ears),
19 in without ears (438 mm) or half-rack (222 mm), and a height in whole
rack units. Each choice is scored by how close the parts found come to
their standard sizes, rack-ear holes, whole rack units and normal print
size; the best fit wins.

Two ways in, both run by the agent on the fetching computer (the one named
in `model/fetch.json`), in the background:

- **Panel inbox.** Put any picture (jpg, png, webp) in `<root>/panels/inbox/`:
  from the app, a file manager or Syncthing. It is drawn to
  `<root>/panels/<name>/` (`name` from the file name, lower case, dashes),
  at the size worked out from the picture (above). An optional
  `<name>.json` beside the picture is a spec (below), only needed to correct
  a wrong guess: the size (`sizeMm`, `u`, `widthMm`) or parts. Redrawn when the picture or its
  spec changes; a file younger than 10 s waits (still copying).
- **Products.** Each product with a `confirmed` front photo gets a `panel/`
  folder next to `front.jpg` (redrawn when the photo or the spec changes).

For developers: `dart run bin/panelart.dart <image> [--u N] [out-dir]` in
`lite/core` runs the same code. Worked examples with their source images:
`lite/panels/`.

Files in `panel/`:

| File | What |
|---|---|
| `panel.png` | The panel at 1x: `scale` pixels per millimetre (2, so 19 in x 1U = 965 x 89 px). Transparent outside the chassis. Draw it with nearest-neighbour scaling at a whole multiple (1x, 2x, 3x), never smoothed |
| `preview.png` | The same at 4x, for people |
| `panel.json` | Size, scale and every part, below |
| `spec.json` | Optional corrections and additions (below). Declared parts replace what was found in their place; everything else is still found automatically |

`panel.json`:

```json
{"v": 1, "id": "apc-smt1500rmi2uc", "name": "APC Smart-UPS 1500", "kind": "ups",
 "scale": 2.0, "sizeMm": [482.6, 88.9], "sizePx": [965, 178],
 "images": {"panel": "panel.png", "preview": "preview.png", "previewScale": 4},
 "source": {"image": "front.png", "license": "..."}, "palette": "monitor-panel-1",
 "features": [
   {"id": "lcd", "kind": "screen", "px": [778, 78, 121, 28], "mm": [389.3, 39.1, 60.3, 14.2],
    "src": "declared", "text": "SMART-UPS 1500", "color": "grey.1", "ink": "blue.4", "bind": "ups.charge"},
   {"id": "led-battery", "kind": "led", "px": [820, 53, 9, 3], "mm": [...], "src": "declared",
    "color": "amber", "state": "off", "off": "#8a5c0c", "on": "#f5c542", "bind": "ups.onBattery"},
   {"id": "port1", "kind": "rj45", "px": [414, 22, 24, 20], "mm": [207, 11, 12, 10], "src": "detected", "flip": true, "label": "1"}
 ]}
```

- `px` is the part's box in `panel.png` pixels `[x, y, w, h]` from the
  top-left; `mm` the same in millimetres. Multiply `px` by the drawing
  scale to place overlays (a lit LED, a highlight on a port with a fault).
- `src`: `detected` (found automatically: a guess, may be wrong or
  missing) or `declared` (written in a spec).
- `kind`: ports `rj45`, `sfp`, `usb-a`, `usb-c`, `vga`, `hdmi`, `serial`,
  `iec`, `dc`, `opening`; audio `combo` (XLR + 1/4 in), `xlr` (`gender`
  `male` / female), `trs` (1/4 in), `rca`, `bnc`, `din5` (MIDI),
  `toslink` (optical); `led`; `screen`; `button`, `power`, `knob`,
  `handle`; `bay` (drive bay); `vent`; `label`, `logo`; `ear`, `hole`
  (rack ears and their mounting holes); `plate`, `recess` (flat areas
  behind other parts). Unknown kinds may be added; draw them as nothing
  special.
- Standard sizes (mm, lying down; `upright: true` turns them a quarter):
  rj45 12x10, sfp 14x9, usb-a 13x5, usb-c 9x3, vga/serial 17x8, hdmi 15x5,
  iec 25x18, dc 10x11, hole 9x5, trs 9, rca 9, bnc 10, toslink 9x9,
  din5 16, xlr 22, combo 24. A part of these kinds is always that size,
  centred where it was found or declared (`keepSize: true` opts out), so
  equal parts are pixel-identical on every panel.
- `led`: `color` is a name (`green`, `amber`, `orange`, `red`, `blue`,
  `cyan`, `white`, `violet`), `state` (`on` / `off`) is how `panel.png`
  shows it, `on` / `off` are the exact colours to paint its `px` box for
  the live state.
- `screen`: `text` as drawn, `color` the glass, `ink` the text colour.
- `bind` (optional): the reading key the part shows (`ups.onBattery`,
  `ups.charge`, ...); `label`: the name printed on or under a port.
- Colours are palette names `ramp.step` (`grey.0` darkest) or `#rrggbb`.
  The palette is fixed in `lite/core/lib/src/panelart/palette.dart`: ramps
  `grey`, `warm`, `blue`, `cyan`, `green`, `lime`, `amber`, `orange`,
  `red`, `violet`, `pink`.

`spec.json` (hand-written, all keys optional except a size):

```json
{"id": "dell-poweredge-r640", "name": "Dell PowerEdge R640", "kind": "server",
 "image": "../front.jpg", "u": 1,
 "corners": [[112, 80], [1890, 64], [1902, 260], [108, 250]],
 "colours": 10, "detect": true,
 "features": [
   {"id": "bay", "kind": "bay", "src": [173, 29, 293, 67], "latch": "orange.2",
    "repeat": {"n": 5, "dx": 366, "from": 0}, "label": "bay #"},
   {"id": "power", "kind": "power", "mm": [457, 2, 9, 8]}
 ]}
```

- `scale`: pixels per mm (2). Size: `u` (rack units, 19 in wide unless `widthMm`), or `sizeMm: [w, h]`
  for anything else (a desktop switch, a pedal, a Eurorack module).
- `mode`: `rebuild` (default: chassis redrawn from parts) or `trace`
  (the flattened photo is the chassis). `ears`: true / false (default:
  found on 19 in panels); `earMm`: ear width (16).
- `logo` parts are cut from the image in two colours (`color` sets the
  ink); `font: true` letters `text` in the pixel font instead. A
  `screen` with `trace: true` shows its picture from the image in palette
  colours (meters, menus); otherwise its `text` in the pixel font.
- `corners`: the panel's four corners in the image (top-left, top-right,
  bottom-right, bottom-left) for a photo taken at an angle; it is
  straightened. Or `crop: [x, y, w, h]`. Neither: the whole image.
- A part's place is `src` (pixels of the source image, easiest when
  reading positions off the photo) or `mm`. `repeat` places `n` copies
  `dx`/`dy` apart (source pixels when `src` is used); `#` in `label` or
  `bind` becomes the copy's number, starting at `from` (1).
- Any other key on a part (`text`, `color`, `state`, `bind`, `flip`,
  `pattern` `slots`/`vslots`/`dots`/`honeycomb` for vents, `latch` for
  bays, `small` for 3x5 text, `clear: false` to letter over the photo)
  is passed through to `panel.json`.
- A declared part replaces any found part in the same place (except
  `plate` and `recess`, which are backgrounds). `detect: false` turns
  finding off.

What finding does today: lit LEDs anywhere; RJ45, SFP and USB-A openings
on light chassis (dark gear needs its ports declared); grilles; rack ears
and their holes; the chassis's flat areas. Screens, buttons, knobs, jacks,
logos and labels are declared.

The same look for the whole app: `lite/style/` (palette, pixel fonts, every
standard part, UI pieces), made by `dart run bin/panelart.dart kit
../style`; see its README.

### Find me one (`discover/`, 2.7.3, roadmap row 33)

For a project's missing cables and adapters (the `missing` lines of "What's
missing"), the app writes `discover/requests/<id>.json`
(`{"id", "project", "from", "t"}`). The fetching computer (the one in
`model/fetch.json`) searches the shops for each missing part (search words
from the two ends, e.g. "USB-A to USB-C cable") and writes
`discover/answers/<id>.json`:

```json
{"id": "...", "by": "<device>", "t": 1764291600, "project": "rack",
 "needs": [{"name": "adapter", "why": "a USB Type-A plug does not go into a USB Type-C",
   "query": "USB-A to USB-C cable",
   "candidates": [{"title": "USB C to USB A Cable 3ft", "source": "ebay", "seller": "eBay: s",
     "price": 5.0, "currency": "USD", "url": "https://...", "a": "usb-a", "b": "usb-c",
     "verdict": "unknown", "evidence": "estimated", "reasons": ["..."]}]}]}
```

or `"error"` (no such project, or no shop key). Each listing's two ends are
read from its title and checked with the compatibility engine against the
two ports; that is never better than `estimated`. Up to three candidates per
part, not known to fail, best verdict and then cheapest first. Requests
older than two days are ignored; each is answered once.

## Goodwill results (`goodwill/results/`)

ShopGoodwill listings. Whichever device runs a scrape (Goodwill Auctions on
the desktop; Android and Windows, in a hidden copy of the app's browser
engine) writes them here, and every device reads them. No server and no SSH.

* `goodwill/results/<slug>-<YYYYMMDD-HHMMSS>.json` and `.csv`: the listings,
  newest 40 sets kept (the writer prunes). Each row: `title, price, bids,
  time_left, ends_approx_utc, buy_it_now, url, item_id, price_value, page,
  category, captured_utc`. `time_left` is as shown when captured;
  `ends_approx_utc` is capture time plus that (estimated). The same rows as
  the standalone `tools/goodwill-scraper`.
* Readers open only links of the form `https://shopgoodwill.com/item/<number>`.
* `goodwill/categories.json`: `{"t", "categories": [{"group", "name",
  "slug"}]}`, the site's category menu as last read by any device, so the
  picker needs no page load. Slugs that are not `[a-z0-9-]` are ignored.
* `goodwill/wants.json`: `{"wants": [{"words", "max"?, "not"?}]}`, Deal
  Sorter's optional wants list. Matches keeps a listing whose title has at least
  half of the words in `words` (all of one or two; "amp" also finds
  "amplifier"), none in `not`, and a price no more than a quarter over
  `max`, and ranks it 0 to 100 (`rankDeals` in `deal_sorter.dart`).

Best deals needs no wants. It scores live listings by price compared with
similar snapshots when available, bid count, time remaining and condition
warnings in titles. Copy all exports the latest row per validated item
across loaded scrapes, with estimated ended auctions listed separately.

In the app: `goodwill_scrape.dart` (scrape and save), `GoodwillFiles`
(read) and `deal_sorter.dart` (Deal Sorter), in `lite/app/lib/src/desk/`.

## Optional AI (`ai/`, 2.7.1, roadmap row 37)

Never required. Any computer that has a local Ollama (127.0.0.1:11434)
publishes reading `ai.models` (group AI, model names, checked every 10
minutes). A request is `ai/requests/<id>.json`:
`{"id", "kind", "from", "t", "text"?, "small"?}`. There are two kinds:
`week-summary` (the last 7 days of events in plain words) and `explain`
(`text` = a finding to explain). Who answers:

- With `small`, the device in use (`from`) answers itself, using its
  smallest model, if it has one.
- Otherwise the first fresh computer with models answers, in the order of
  `model/ai.json` `hosts` (default wc-alpha, then wc-beta), else any
  computer with models. It uses its biggest model.

The answer is `ai/answers/<id>.json`:
`{"id", "by", "model", "t", "text"}`, or `"error"` in place of `"text"`.
Requests older than 2 days are left unanswered. Core: `requestAi(root, me,
kind, text:, small:)`, `aiAnswer(root, id)`, `aiHost(root, reports, now)`.
Nothing goes to the internet: prompts go only to 127.0.0.1.

## Reading the folder from Dart (`package:monitor_core`)

The app reads everything through core; it never parses files itself.

| Need | Call |
|---|---|
| Open the folder | `SyncFolder(root)`; `exists`, `sharedBySyncthing` |
| Every device's latest report | `readReports()` -> `Map<id, Report>` (a half-synced file keeps showing the previous report; files over 1 MB are skipped) |
| Things | `readThings()` -> `Map<id, Thing>` (`Thing.report`, `.host`, `.params`) |
| Status in words | `assess(reports, myId:)` -> `Assessment` (`devices`: `DeviceStatus` with `level` ok/inactive/warn/fault, `title`, `detail`, `fresh`, `age`; `network`: `NetworkStatus` with split `groups`); `thingStatus(thing)`; `freshLimit(r)`, `ghostAfter` (3 days) |
| Any value | `Report.field('battery.pct')`, `.number(path)`, `.flatten()`, `.readings`, `.node`, `.controls`, `.raw` |
| History | `readHistoryRange(deviceDir, HistoryRange.day/week/year, now)`, `seriesOf(lines, path)`, `chartValue` |
| Patterns | `findPatterns(readDetail(dir, now), readHourly(dir, now), names:, upHours:)` (heavy: run off the UI thread) |
| Hierarchy checks | `checkTopology(devices, things)`; `health()` -> `FolderHealth` |
| Live rate | `writeWatch(myId, myName, now)` every `watchIntervalSeconds` while visible, `clearWatch` when hidden; `watchers(now)` |
| Log | `readLog(id)` |
| Settings | `Retention.load(root)` / `.save(root)` |

## What stays stable

* Paths, file names and every key listed in this file keep their meaning.
  Fields and reading keys are only added, never renamed or removed without a
  `v` bump, and a `v` bump is announced in `docs/COLLABORATION.md` first.
* The public `monitor_core` API above keeps its names; additions are fine.
  A breaking change is done by the backend owner, with the app updated in the
  same PR.
* This file describes only what is written today. A planned field is not
  listed here until a collector writes it.
