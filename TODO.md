# Monitor App Short-Term Work

> **History.** This list is for the old 1.x (.NET) app. Monitor App 2.x follows [`docs/ROADMAP.md`](docs/ROADMAP.md).

This file contains active and near-term tasks only. Read it with the required documentation preflight before changing the repository.

## Current milestone: two equal peers

- [x] Record the confirmed decentralized product direction and supersede controller/Headscale deployment guidance.
- [x] Reconcile the agreed inventory/planning, actual-versus-design, cable, physical-constraint, sourcing, automation/notification, distributed-local-AI, and phased-roadmap scope across the documentation without claiming implementation.
- [x] Make repository preflight, collaboration, progress reporting, and documentation-only verification risk-based to reduce unnecessary usage.
- [x] Add the shared Claude/ChatGPT work board (`docs/COLLABORATION.md`); active claims live there, not here.
- [x] Inventory reusable controller-era contracts, P-256 proof code, SQLite stores, telemetry/spool logic, collectors, Android code, and update verification; identify exact extraction/deletion steps (T057: unused `MonitorApp.Domain` deleted; the extraction and deletion steps for Controller, Agent.Service, Persistence, Agent.Core and Android.Core are in `docs/DECISIONS.md`).
- [ ] Execute the T057 extraction plan: stop publishing controller and legacy agent archives, then delete Controller, Persistence, Agent.Service, Agent.Core and enrollment-only Android.Core types.
- [x] Define versioned peer contracts for discovery hint, bilateral pairing, authenticated reconnect, capability exchange, origin stream query, replication cursor, and explicit compatibility failure.
- [x] Define and implement the peer-local SQLite schema for application identity/trust, entities/relationships, origin observations, replicated observations, cursors, capability catalog, collector assignments, and adapter health.
- [x] Implement and test the peer host boundary, durable pairing/session coordinator, and signed origin-replication coordinator.
- [x] Compose a Windows engineering-preview node with DPAPI-protected identity, peer listener, outbound reconnect transport, and loopback administration/query page.
- [x] Implement and compose initial fresh-peer invitation/pairing through explicit initiating and contacted-peer approval with bilateral proof and trust persistence.
- [x] Complete production collection and local query/replication composition without a controller or central database.
- [x] Add the real two-peer integration test: separate file-backed SQLite stores; pair; exchange; disconnect; collect offline; restart; reconnect; converge; prove ordered origin identity and no duplicate/conflicting sequences.
- [x] Add security tests for network membership without app trust, wrong-key/substitution/replay/revocation, safe errors, private-interface binding, and credential redaction.

## Capability and collection foundation

- [x] Implement the versioned namespaced capability-module contract and canonical observation catalog metadata.
- [x] Enforce observation identity/source/time/unit/quality/freshness/cost and explicit unsupported/denied/stale/unavailable states.
- [x] Add deterministic purpose-built inspector selection with truthful generated fallback tests.
- [x] Add registration tests that allow aggregate operational network metrics but reject ordinary packet/content/flow/communication-identity declarations.
- [x] Add separately enabled defensive-security capability policy with evidence/confidence, permissions, local processing, and bounded retention.
- [x] Define and validate the smallest universal object envelope and typed relationship contract needed to keep actual state and named design scenarios separate; include distinct product/offer/instance identity and the connector-length cable slice without starting sourcing, automation, or AI services.
- [x] Add the standalone T301 design-planning foundation: named project revisions, multi-standard racks and nested subracks, pedalboards, audio/MIDI/CV and pedal DC planning, evidence-aware physical constraints, broad connector knowledge, and a design-only interaction prototype. Persistence, authoritative client integration, actual-inventory promotion, complete RF coordination, and hardware validation remain separate work.

## Observed devices and LAN topology

- [x] Define and test stable observed-device/component identity, typed attachment evidence, and explicit collector-assignment history independent of collection host; IP addresses cannot act as strong merge identity.
- [x] Implement a provisional read-only Yamaha AG06MK2 Windows adapter spike from connected hardware; preserve configured identity/collector, driver and attachment evidence, freshness, explicit unavailable/permission/error states, and the tested host-reassignment boundary.
- [x] Define physical LAN entities for switches, ports, VLANs, uplinks, peers, and peripherals separately from the Tailscale overlay. (Contracts `LanTopology`; self-observed only, switch/port are types plus unknown-upstream placeholders.)
- [x] Register `SelfLanCollector` in the Peer.Node on a schedule (startup plus every 60 s): link up/speed/duplex/MTU as signed observations through the ingestion bridge (`lan.link.{if}.*`), self-observed entities/relationships persisted, `ValidTo` set for vanished interfaces (T041).
- [x] Add Android coarse transport mapping from `NetworkTransportSummary` into the LAN model (T050).
- [x] Peer-state and update history feed for the UI time-travel timeline: transition store, loopback endpoints, `IHistorySource` (T052).
- [ ] Validate the LAN collector on a real Windows host.
- [ ] On a real Android device: read `NetCapability.NotMetered` and `LinkDownstreamBandwidthKbps`/`LinkUpstreamBandwidthKbps` in `AndroidDeviceReader` and pass them to `NetworkTransportSummary.Create` (not wired: no Android SDK to compile against), and verify transport changes (Wi-Fi to cellular, VPN, airplane mode) end ValidTo as the tests expect.
- [ ] Implement one bounded managed-switch adapter spike selected from available equipment; preserve reported/inferred evidence and reconcile multi-peer reports by strong identity, not IP.
- [ ] Keep collector ownership explicit, credentials local, and failover disabled until another peer is separately provisioned; test these boundaries.

## Platform and release gates

- [x] Android peer slice: portable outbound-only runtime (`MonitorApp.Peer.Mobile`), pairing invitation payload, Android readings through the peer ingestion path, foreground-service host, real loopback two-store integration test (T031). APK build, emulator, and physical-device behavior are unverified.
- [x] Desktop "Add a phone" admin section: server-rendered inline-SVG QR (10-minute invitation) plus a one-time typed short code; phone pairs with address + code via a rate-limited, proof-authenticated lookup (T032). Desktop approval stays mandatory.
- [x] Shared client as a mobile command center (T040): UI moved to `MonitorApp.Client.Ui` (adaptive shell: side navigation wide, bottom bar plus menu overlay below 720 px, card lists instead of tables, 44 px touch targets); `MonitorApp.Client.Mobile.InProcessPeerDataSource` serves the phone's own and replicated desktop data with push updates and `BeginViewing`; new Devices home, Alerts, and typed-code/pasted-invitation pairing sections; `MonitorApp.Android` now hosts the Avalonia UI. Android compile, APK, `packages.lock.json` refresh (new `Avalonia.Android` reference), and on-device behavior are unverified (needs CI/workload).
- [x] Android camera QR scan service (T046): `IQrScanner` + `IQrPairingSource.ScanAndPairAsync` (UI binds a "Scan QR" button; typed code stays the fallback), camera2 `QrScanActivity`, ZXing luminance decode, CAMERA permission with graceful denial. Android compile, permission flow and on-camera behavior are unverified (needs CI/workload/device); the Avalonia "Scan QR" button is owned by the UI team.
- [x] Dive interface (UI decision 2026-11-22): `DiveViewModel` (Client.Core) builds the home grid ordered by attention, an attention tile with "Dive to the cause", pending-approval tiles, device pages (gauges, chambers, relations, actions through `ControlsViewModel`) and part pages (fill and why it matters, from `HealthReason` only). It also handles breadcrumbs, the back chip and Escape, selection sync, and recorded mode, which disables actions. `DiveView` is the default Ecosystem workspace: a 4/2/1-column grid, 44 px targets, a zoom of about 250 ms, and `WorkspaceShell.ReducedMotion` to turn it off. The outline plus inspector is one toggle away.
- [x] Dive follow-ups (part 1): CPU and network-rate sparklines from real history plus live refreshes (`DiveTrendBuffer`, `Sparkline`); sampling-interval and acknowledge-alert actions on device pages via `ControlsViewModel`; phone grid with two compact tiles when each gets about 170 px; one-row timeline in the Dive; deterministic zoom completion for tests (`DiveView.CompleteAnimations`).
- [x] Alerts mode in the Dive's language: `AlertsView` home grouped by state (needs you, active, acknowledged this session, resolved in 24 h) with approvals on top, row-cards with severity shape and word, device and part, age, live reading and sparkline; an alert page (observed value and threshold parsed from the alert detail, affected part with "Dive into", timeline, Acknowledge and rule mute 1 h/24 h with tier text, off in recorded views), shared `PageZoom`, phone back chip. Covered by `DiveViewTests.AlertsGroupByStateAlertPageActsAndDivesIntoTheDevice`; screenshots `alerts-*` in the manual generator.
- [ ] Alerts-mode follow-ups: the alert list is always "now" (a recorded view only disables actions; listing alerts as of a past moment needs an as-of alert query); acknowledged state and mutes are not in `AlertDto`, so "Acknowledged" lasts the session and an active mute is not shown (add both to the alert list); observed value and threshold come from parsing the threshold rule's detail text (add structured fields to `AlertDto`); a rule's part is inferred from its id (cpu, disk/storage, memory, battery); Activity/history and Settings modes still use the older list views; the shell timeline is not slim in Alerts.
- [ ] Dive follow-ups: planned (dashed violet) items once the scene carries plans; a sync-transfer sparkline needs a recorded replication-transfer signal (none exists; only network counters are in history); sparklines in a recorded view (would need a history read around the as-of time; hidden today); acknowledged state is remembered only for the session because `AlertDto` carries no acknowledgement (add it to the alert list); offer 1 s/5 s sampling only if the peer policy minimum (10 s) changes; markers on the slim timeline overlap the scrubber track, so a drag that starts on a marker jumps to that event instead; verify the zoom, touch targets and two-column phone grid on a real desktop and phone (headless tests only).
- [ ] Android: device/emulator verification of the foreground service, Doze/battery-optimization behavior, Keystore identity, and cleartext-over-VPN gRPC; regenerate `src/MonitorApp.Android/packages.lock.json` with the workload; signed sideload APK on GitHub releases (release workflow untouched so far).
- [x] Wire `PeerRetentionService.RunAsync` into the peer node (startup plus hourly), expose pin/unpin incident actions on the loopback local API (`GET /api/v1/incidents`, `POST /api/v1/incidents/pin`, `POST /api/v1/incidents/{id}/unpin`), and handle `RANGE_PRUNED` on the receiver (range stored as intentionally absent, cursor resumes after it; origin pushes carry the range too) (T041).
- [ ] Add a pin/unpin control to the Avalonia client (the local admin page has one, T056); decide whether pins replicate between peers (they are local today).
- [x] Live sessions (T038): held-open `PeerSession` with live origin push both ways (target < 1 s; measured about 25-170 ms on loopback), one long-lived phone session per paired desktop (periodic connect-drain-close removed; `SyncOnceAsync` kept as fallback), bounded in-flight batches, heartbeat-based dead-session detection with capped-backoff reconnect from cursors, adaptive sampling (about 1 s while any trusted peer or local UI views, normal otherwise) via `LiveInterest` leases, in-process `PeerStore.Live` observation stream, and loopback SSE `/api/v1/live`.
- [x] Relay of live interest across one hop (T055): a trusted relay passes a viewer's interest to the subject over its own session while the lease lives. Follow-up: multi-hop replication of the subject's records to the viewer is not implemented, so a phone reaching B only through A still needs A to forward B's data.
- [ ] Live-session follow-ups: Android head wiring (`MobilePeerRuntime.BeginViewing`/`LiveObservations` from the UI, foreground-service lifecycle against a real device, mobile-network changes, Doze); push alerts over the held-open session (alerts are pulled every 5 s on it today; wire `AlertDeliveryService.WaitForPushAsync`); Avalonia client consuming `/api/v1/live` and `BeginViewing`; validate behavior over real Tailscale and flaky mobile links.
- [x] Alerts slice (T037): deterministic single-owner rules (peer not seen, observation Unavailable/Error, disk-free/CPU thresholds), durable alert events and per-recipient outbox, `AlertPull`/`AlertBatch`/`AlertAck` on PeerSession, phone inbox, Android notification and alert list, `GET /api/v1/alerts`. Android notification posting is unverified.
- [x] Remote monitoring control (T039): phone-to-desktop signed `ControlCommand`/`ControlResult` over the authenticated `PeerSession` (pause/resume collection, sampling interval within 10 s-1 h, alert acknowledge and mute/unmute, pairing approve/reject), per-peer grants, durable idempotent results, append-only audit (`GET /api/v1/audit`), biometric user-presence key (`IUserPresenceSigner`, local-admin-approved enrollment) for elevated/high-risk commands, `MobilePeerRuntime.SendControlAsync`/`ReadPendingPairingsAsync`, Android Keystore + BiometricPrompt signer.
- [x] Client data layer for remote control: `IControlSource` (Client.Core) implemented by `InProcessPeerDataSource`; refusals/unreachable/biometric failures are `ControlOutcomeDto`s, `DescribeTier` tells the UI before sending whether a biometric prompt appears.
- [ ] Remote-control follow-ups: Controls UI section (views over `IControlSource`, owned by the UI team) on desktop and phone (shows tier/why a biometric prompt appears, pending pairings, mutes, audit); local approval UI for presence-key enrollments and grants (the loopback API exists); desktop-local biometric for high-risk UI actions (Windows Hello, fprintd); device verification of the Android `AndroidKeystoreUserPresenceSigner` (per-use auth, key invalidation on fingerprint change, API 28-33 behavior); enrollment at pairing time as an alternative to the dedicated command; a local grant step in the pairing-approval UI (default is deny until granted). Done in T047: pause/interval overrides persist across desktop restart; alert mutes are per recipient.
- [x] Desktop-local user presence (T045): `LocalPresenceService` in the local API (challenge/enrollment/removal, policy default required-when-enrolled), `ILocalUserPresence`/`ILocalPresenceProvider` in Client.Core with `LocalApiClient` integration, fprintd and Windows Hello providers. Verified on Linux with real host/process tests; Windows Hello and real fprintd hardware unverified.
- [ ] T045 follow-ups (UI team and hardware): inject a provider into `LocalApiClient.Presence` in the desktop client (Windows: `WindowsHelloPresenceProvider`; Linux: `LocalPresenceProviders.CreateDefault`), show "fingerprint not set up"/enrol/remove and the prompt reason, make the admin web page use the client or hide approve buttons when enforced; test on a real Windows Hello device and Fedora/Ubuntu with fprintd; consider a TPM-backed Linux key and audit entries for presence enrollment/removal.
- [ ] Alerts follow-ups: wire `AlertDeliveryService.WaitForPushAsync` into held-open live sessions (phone currently polls every 5 s on them); user rule editor; debounce/cooldown/escalation; ownership reassignment on collector failover; alert list in the desktop page; device verification of notifications and POST_NOTIFICATIONS flow.
- [x] Alerts slice (T037): deterministic single-owner rules (peer not seen, observation Unavailable/Error, disk-free/CPU thresholds), durable alert events and per-recipient outbox, `AlertPull`/`AlertBatch`/`AlertAck` on PeerSession, phone inbox, Android notification and alert list, `GET /api/v1/alerts`. Android notification posting is unverified.
- [x] Alert push and debounce (T042): held-open live sessions push alerts (`AlertDeliveryService.WaitForPushAsync`), phone slow pull is a 30 s safety net, rules hold for a configurable duration and a resolved alert has a re-fire cooldown, `GET /api/v1/alerts` carries per-recipient delivery state. Measured loopback latency about 0.2 s; real Tailscale/Doze latency unverified.
- [x] Alert acknowledgement state and escalation (T051): acknowledgements (phone command or loopback `POST /api/v1/alerts/{id}/acknowledge`) are exposed by `GET /api/v1/alerts`; a Critical alert unacknowledged for `EscalationAfter` (15 min) is re-delivered once, marked as an escalation, surviving restarts. Android escalation presentation (distinct channel) is unverified.
- [x] User rule editor (T054): per-peer threshold and enable/disable overrides for CPU, memory, disk and peer-not-seen over the loopback API, `LocalApiClient` and `IControlSource` (remote edits elevated and grant-gated). No UI yet.
- [x] Local admin page operator sections (T056): alerts + acknowledge, rule editor, grants, recent history, pins, update approve. Follow-up: presence-gated actions (grants, update approve, enrollment approve) cannot be completed from the browser; use the desktop client until it has a presence provider.
- [ ] Alerts follow-ups: rule editor UI (desktop and phone), severity/hold-time editing and custom rules; mute state in `/api/v1/alerts` (mutes exist per recipient but are not exposed there); acknowledge/escalation controls in the desktop and phone UI; per-recipient or multi-stage escalation; revisit the T042 hold/cooldown defaults with the owner; ownership reassignment on collector failover; alert list in the desktop page; device verification of notifications and POST_NOTIFICATIONS flow.

- [ ] Adapt Windows, Fedora, Ubuntu, and Android hosts to the peer service and prove platform-local identity storage, lifecycle, pairing, reconnect, collection, and query behavior.
  - Progress: Linux engineering preview, verified in an Ubuntu 24.04 container: the peer node targets `net10.0`, stores its identity in an owner-only `identity.p256` file, and runs the node tests on Linux. Fedora, packaging, `systemd`, SELinux, and a Linux service remain unproven.
- [ ] Always-on service decision (Windows and Linux peers run as a system service): host, data dir, DEB build, hardened unit, and Windows scripts are written. Verified only on an Ubuntu 24.04 container without systemd PID 1: host start/stop/restart tests, `.deb` build, `dpkg -i`, running as the `monitor-app` user, `dpkg -r` keeps data, `dpkg --purge` deletes data/config/user. Unverified: `systemctl` start/notify/hardening (`systemd-analyze security`), upgrade, RPM build and Fedora/SELinux, Windows service install/DPAPI under `NT SERVICE\MonitorApp`/ACLs/recovery, MSI, Tailscale-interface bind and firewall.
- [ ] Add clean install, upgrade, restart, recovery, and uninstall tests for Windows service, Fedora RPM, Ubuntu DEB, and Android package paths.
- [ ] Install smoke (`.github/workflows/install-smoke.yml`, `eng/smoke/`): workflow written but never run on GitHub; first run will show which assumptions (ports, JSON field names, upgrade not restarting the unit, Windows virtual-account/DPAPI start) are wrong. The Ubuntu job now also drives the node's own update agent end to end on real systemd (local HTTPS release server with a test CA in the system trust store, real ReleaseTool-signed manifest, approve over the antiforgery local API, root helper units, health marker, then a 0.9.3 package whose node reports the wrong version to force a rollback); also unrun on GitHub, and the rollback case is expected to show whether the node records `RolledBack` (after a rollback the restarted node may reconcile before the helper writes its result, leaving `Failed`; see TESTING.md). Follow-ups: fail on `systemd-analyze security` score once a target is chosen, Windows zip-to-zip upgrade and in-place `MonitorAppUpdate` apply, Fedora systemd/SELinux and rpm in-place update.
- [ ] Preview pipeline follow-ups: first real run of `preview.yml` (verify `gh` draft-release upload/download/publish, Fedora container rpm, Android signing); Windows in-place apply is implemented (T043, detached SYSTEM helper task) but unproven on a real Windows host; optional fingerprint/biometric step-up before approving an install; desktop app update-status/approve UI (API exists); user decision pending only on whether to ever default to `auto` (switch is `MONITOR_APP_UPDATE_POLICY=auto` in `/etc/monitor-app/node.conf`).
- [x] Phone-side update approval (T044): `UpdateStatusRequest/Response` read and high-tier `ApproveUpdate` control command (biometric presence, new deny-by-default `UpdateApproval` grant, bound to staged version + artifact SHA-256), `MobilePeerRuntime.ReadUpdateStatusAsync`/`ApproveUpdateAsync`, desktop wiring through the same controller as `POST /api/v1/update/approve`. Follow-ups: add both to the client-facing `IControlSource` once that interface exists (not in this base), phone UI for update status/approval, local API/UI toggle for the `UpdateApproval` grant (the grant endpoint accepts `updateApproval`), real-device verification.
- [ ] Preserve signed update-manifest verification and implement tested platform-specific apply/rollback.
  - Progress: library done and tested in `MonitorApp.Update` (check/verify/stage/state machine, Linux dpkg/rpm applier incl. a real dpkg sandbox test, Windows side-by-side applier on real temp dirs, Android offer). Done: node wiring (`NodeUpdateAgent`, health marker, root helper, package seeding, approve API; approve policy confirmed). Remaining: run the Windows helper (`schtasks` launch, task SDDL, `ScExeServiceController`, service through the `current` symlink) on a real Windows host/CI service; test rpm on Fedora; apt/dnf repository integration; Android UI + PackageInstaller intent + APK signing-certificate match; trusted public key now ships in the package as `update-key.json` (verify on real hosts).
- [x] Add bounded historical query/reconstruction (versioned `/api/v1/history`, `/state`, `/catalog`; resolution field `raw`) and a plain test-only local page. Follow-up: tiered retention/rollups (7d raw, hourly to 1y) and the separate Avalonia client consuming these endpoints.
- [x] First shared Avalonia client (`MonitorApp.Client.Core` + `MonitorApp.Client.Desktop`): overview, current state (push/poll), history with chart, as-of, pairing approve/reject and revoke. Follow-up: visual/manual verification on Windows and Fedora, QR camera scan, push source for the desktop head's live state. Alerts, Devices, and the Android head are done (T040).

## Deferred until the functional peer foundation works

- Final living-schematic and exploded-architecture rendering.
- Game-like interactions and cinematic transitions.
- Full cable inventory UI beyond the bounded object-model slice; QR and dedicated scanner workflows are outside the required path.
- Integrated physical/audio/electrical constraint services, complete RF coordination, and authoritative plan comparison beyond the standalone T301 evaluator.
- Product sourcing, seller adapters, price and availability history.
- Durable automation ownership, notification outbox, Android/desktop push delivery, and historical rule simulation.
- Distributed local-AI capability routing, tools, and derived-artifact provenance.
- Operational control actions beyond monitoring controls (power, services, scripts), multi-user roles, transitive trust, automatic collector failover, and shared-metadata consensus.

## Monitor App 2.x project planning

- [x] T076: add session drafts for named projects, rack layout, equipment, tasks, and references back to monitor reports.
- [x] Save project goals, rack positions, monitored equipment references, and tasks through `ProjectStore` (roadmap row 6).
- [x] Save a known equipment height before assigning a rack position.
- [ ] Verify saved plans on a second synced device.

## Monitor App 2.x settings requests

- [x] T078: show the status of requests sent from this device in Setup and updates.

## Monitor App 2.x pattern history

- [x] T077: show recorded daily pattern values on device pages through `monitor_core`, including dates and gaps.
- [x] Expose the UPS reading source and archive trends when the collector supplies them.

## Monitor App 2.x pixel-art room UI

- [x] Make the live room the launch view and keep the UPS, network map, and Setup within reach.
- [x] Apply the shared panel-art style to room navigation and editing, main controls, status, and Dive readouts.
- [ ] Carry the pixel style through the remaining screens.
- [x] Show explicitly linked faceplates on the live map and device pages. Keep recorded maps tied to the data captured at the selected time.
- [x] Style the shapes browser, preview, and space switcher from the shared pixel palette.
- [x] Style the wall and floor picker and preview finishes before saving them.
- [x] Style the real SSH terminal, touch keys, confirmation dialogs, and connection states on the monitor glass.
- [ ] Style the Fedora desktop session on the glass when the Guacamole client is wired into the app.
- [ ] Verify SSH on Wilson's laptop and tablet over the tailnet.
- [ ] Add the panel photo inbox and product-linked artwork after core exposes the required calls.
- [ ] Verify room navigation and layout on an installed phone and tablet.
- [x] Show declared physical cables during room editing.
- [x] Confirm the browser handoff for Guacamole with the gateway address and a clear cancel action.
- [x] Preserve fractional millimetres when displaying or editing modeled objects and flag invalid placement dimensions before saving.
- [x] Add detailed models of the POD Go, Stiletto Studio-5, tenor trombone, euphonium, Pixel 9 Pro XL, Galaxy Tab S9 FE+, two HP laptops, and Yamaha AG06MK2.
- [x] Model clearance under the POD Go treadle with a separate pivot and heel stop.
- [x] Join the POD Go treadle sections and seat the rear details on the case.
- [x] Room up close: readings readout on the thing, its own settings as buttons, the floating "!" opens the problem, poster crates open their container, the file cabinet opens its files page, UPS banner only when it needs attention, the old device page behind "Everything".
- [x] Creative inventory: full grid of things (button in the room, or E), lift one out and it folds away.
- [x] Status signs, first batch: UPS gauge, disk jars, Zzz, smoke, alert sticky notes.
- [x] Status signs, second batch: fans, heat shimmer, packet dots, arrival capsule, daylight windows.
- [ ] Status indicators from real readings (rack LEDs and fans, heat shimmer, packet dots, Syncthing mail tube, daylight window; thermometer, outage calendar, desk radio, charging dock, plant).
- [ ] VCR replay: the room as a taped replay with a timeline; objects show the readings of that moment.
- [ ] Confirm the brass instrument makes and models, case and finish variants, desktop chassis, monitor models, and audio peripherals before matching the remaining shapes to owned equipment.
- [ ] Implement plug-to-port room cable editing and elastic routing over bridges. The proposed scene and core contract is in `docs/ARCHITECTURE.md` under Room cable routing proposal.
- [x] Author the Tecmojo 11120102 open frame and its separate 1U vented shelf. Allow replacing an existing room rack's model while keeping its placements.
- [ ] Have core use each rack shape's mounting datum for slot projection and support mounting separate accessory shapes by rack unit. Cover the Tecmojo frame's upper units and independently mounted shelves.
- [x] Rework the Studio-5 from Schecter's straight-on reference, seat the bass and a reference XLR microphone on separate stands, and add a music project space with the POD Go, a reference Fender amp, and a rack-mounted 828.
- [ ] Match the reference Fender amp and handheld XLR shape to Wilson's exact amp and an owned microphone once identified.
- [ ] Test a consistent scene pixel grid and material style across a furnished room at phone and tablet sizes before changing the default view.
- [ ] Add owned cable entry and match the three music setup links to available stock by connector ends and routed length. Persist each assignment and show missing or unknown requirements.
  - [x] Plug an owned Inventory cable between two room sockets by connector fit, at its Inventory length; one place per cable; too short reported (claude/project-thread-bcamsc).
  - [ ] Socket genders on shapes (XLR male/female), the three music links suggested automatically, dragging plug ends in the scene.
- [x] Add a reusable solid geometry workflow for pixel art, use depth-tested hardware in the Studio-5, and let people trace a shape and the local model draft it from the same format.
- [ ] Reauthor the remaining catalog in the new art style and inspect each model's silhouette, ports, supports and surface materials at room distance and close up.
- [ ] Benchmark the new room image and verify continuous camera motion and readability on Wilson's installed phone and tablet.
- [x] Record the confirmed visual system direction and the approved Studio-5 image in the collaboration handoff for Claude.
- [x] Add the original M-Audio BX5a with original-model front and rear references.
- [ ] Rebuild the trombone from Wilson's photo of the bell-down instrument with a rotary valve and nested F-attachment tubing.

- [x] Add the desktop inventory gallery with equipment photos, combined function and port search, connection checks, and an interactive cable editor (chatgpt/desktop-inventory).

- [x] Apply the Windows 98 desktop style to inventory and make the curved cable drawing the editor surface (chatgpt/desktop-inventory).

- [x] Populate inventory pictures from existing equipment models and enlarge them through the thumbnail viewer (chatgpt/desktop-inventory).

### T401 · Launch, rendering and desktop reliability
- [x] T401 Defer the hidden launch scene, reuse room textures, restore native mouse tracking, preserve minimized windows, and verify the two-page Goodwill flow on an Android emulator and Windows WebView2.
- [ ] T401 Recheck the reported launch crash on the physical Pixel, and tablet session recovery with a signed build.
- [x] Web Browser: thin toolbar, opens full, page zoom, own wheel and trackpad scrolling on Windows (Wilson 2026-12-14).
- [ ] Confirm trackpad scrolling and zoom on Wilson's Windows laptop from its log and his use.
- [x] Desktop size setting and smaller default; Terminal keyboard focus after sign-in (Wilson 2026-12-14).

- [x] T402 Refresh System and the tray, keep scaled windows reachable and sort current or saved Goodwill results without SSH.
- [ ] T402 follow-up. Profile memory after WebView disposal and GPU scene entry on physical Android hardware. The optimized x64 emulator exceeded 250 MiB RSS after sorting and in the store.
- [ ] T403 · Rank Goodwill listings without wants and copy the full set.
- [x] T403 · Automatic ranking and complete Deal Sorter clipboard export implemented.

- [x] T404 · Build desktop telemetry utilities over live device and attached equipment reports.
- [x] T404 · Save local desktop layouts and add a visual rule builder with compound conditions.

### T404 · Desktop

- [x] Desktop monitoring tools, layout preferences and the compound rule editor in draft #187.
- [ ] Validate installed Windows and Android interactions and mixed-version rule handling. Longer-range comparisons and synchronized replay across windows remain follow-up work.
