# Hither

A hobby macOS menu bar app (Swift 6, SwiftUI, macOS 14+) that moves William's Magic Keyboard and Magic Mouse (and, untested, a Magic Trackpad) to whichever of his two MacBooks he's at: one click when the other Mac is awake and linked, and a guide (Help Me Connect It…) when the other Mac is asleep, off or away. Free, MIT, support only on a best-endeavours basis through GitHub Issues, distributed as a notarised DMG on GitHub Releases, installed the standard way by dragging to /Applications like Gloaming and SpectraSpace (never the App Store, so private APIs are fine). Same structure and release flow as Gloaming. Keep it small: no dependencies apart from Sparkle, and no features beyond moving devices (William explicitly doesn't want clipboard sharing, "transfer before sleep" options and the like).

## Shared context

Synced from wwarby/claude-config @ 11605c7 (2026-12-09). William's global rules that are safe to publish are copied into `notes/shared-context.md`, and the shared skills that apply into `.claude/skills/` (disk-hygiene, visual-qa, store-release, seo-and-aso, learn-from-conversation, sync-shared-context). Items marked `<!-- shared: ... -->` are copies: change them upstream (learn-from-conversation), not here. This repo is public, so personal sections stay in the private repo only. Sync again when this is over a week old. The rules in this file override the shared ones.

## Architecture

- `Core/` is a Swift package, tested with `swift test`:
  - `HitherCore` is pure logic. `SwitchCoordinator` runs a pull (ask the other Mac to let go, then page each device until it answers, with hints and a slow watch), a release, a send, and answers the other Mac's requests. `PowerPolicy` decides what to let go of on sleep/shutdown and take back on wake. `PeerProtocol` has the link code (and its as-you-type formatting), key derivation (HKDF), signed messages (HMAC-SHA256) and the replay guard. `NearbyPairing` is code-free linking: a Curve25519 key exchange on a public rendezvous plus a six-digit check both Macs show. `HelperProtocol` is the `hither-bt` contract. `HitherSettings`, `DeviceInfo` classification, `StatusText` (menu wording) and `InstallLocation`.
  - `HitherSystem` is the macOS side: `HelperBluetooth` (in-process reads, changes via the helper), `LANTransport` (Network.framework, Bonjour + remembered address, one line of JSON each way), `BLETransport` (CoreBluetooth GATT, Mac to Mac, chunked), `PeerLink` (races the transports, signs and checks; a new key is only tried, and saved once the other Mac answers), `NearbyLink` (the rendezvous, on its own LAN and BLE transports; the link's transports pause while it runs), `PowerMonitor` (IOKit sleep with a held acknowledgement, wake, lid/clamshell, power off), `SelfInstaller`, `HitherLog`.
  - Tests: `HitherCoreTests` (fakes model the hardware rules) and `HitherSystemTests` (two real LAN transports over loopback, link signing end to end, the helper runner against stand-in scripts).
- `Helper/` is `hither-bt`, embedded in `Contents/MacOS`. One Bluetooth change per run, one JSON line out. SIGINT stops a page or pairing cleanly.
- Linking is optional; it only lets one awake Mac ask the other to let go. Don't make it a required setup step. Without it (or with the other Mac asleep/off/away) the owner is guided: switch off and on, or the cable.
- `Troubleshooting` (HitherCore) words the Help Me Connect It… steps; `TroubleshootView` shows them while Hither keeps trying. When a device won't come over, guide the owner, never just say it failed (William's explicit ask).
- `App/` is the menu bar app: `AppController` owns everything, `MenuContent` is the menu, `LinkView` the one-off linking window. `LSUIElement`: no Dock icon.
- `project.yml` is the XcodeGen spec; never edit the generated project.

## Bluetooth rules (partly measured; the rest from research)

These are assumptions from blueutil, Magic Switch and forum reports until the two-Mac checklist (`notes/manual-test-checklist.md`) confirms them; update this section with what's measured. Don't "simplify" them away without that evidence.

- A Magic device keeps one pairing and ignores other Macs while its Mac is reachable, asleep included. The holder must forget it (`-remove`, private) before another Mac can pair it.
- Never `openConnection` to an unpaired device: bluetoothd then pairs it itself and shows a "Connection Request" dialog. Pair with `IOBluetoothDevicePair`; reconnect with `openConnection` only when this Mac holds the pairing.
- `remoteNameRequest` never calls back on macOS 26+: useless as an "are you awake?" probe.

Measured on macOS 27.2.1 with a Magic Keyboard with Numeric Keypad, one Mac, through the app (the helper run from Terminal gets "Bluetooth permission denied"):

- `IOBluetoothDeviceInquiry` is dead for third-party processes: `start()` returns 0, then nothing (no started, no found), in the helper and in the app. `recentDevices` is empty too. So Hither can't find an unpaired keyboard; System Settings' Nearby Devices can. A CoreBluetooth LE scan works but a Magic Keyboard doesn't advertise over LE.
- `-remove` (release) works and is instant. `IOBluetoothDevicePair` works without any dialog.
- Re-pairing right after a release: two quick 0x02 failures (the old link still closing), then paired about 4 s after the release, 0.3 s per attempt. Retry fast.
- About 30 s after a release with no new pairing, the keyboard stops answering pages (0x04 after 16 s) until it's switched off and on; after that it paired in 11 s.
- Do Bluetooth changes in a fresh process (the helper). Reads in the app are fine.
- Letting go on sleep and power off is a menu option, **off by default** (William, 2026-12-09), because a let-go keyboard goes quiet after ~30 s. When on: let go on sleep (IOKit willSleep, holding the ack until done) and on power off (applicationShouldTerminate while NSWorkspace.willPowerOff), except clamshell sleep; take back on full wake (display awake), never on a dark wake, never what the other Mac holds or is claiming.
- A device that's held by a crashed/powered-off Mac needs switching off and on; the menu says so after 25 s.

## Build, test, release

```bash
xcodegen generate
(cd Core && swift test --scratch-path ../scratch/core-build)
xcodebuild -project Hither.xcodeproj -scheme Hither -configuration Debug -derivedDataPath scratch/DerivedData build
Tests/Functional/functional-test.sh     # real keyboard paired here; tap Shift during pulls
```

- Run the functional test and `notes/manual-test-checklist.md` (two Macs, sleep, shutdown) before each release.
- Versions are year.month.n (`MARKETING_VERSION` in `project.yml`). The build number is the UTC build time (`YYYYMMDDHHMM`), so it always rises; Sparkle compares it. Never go back to the commit count: squash-merges shrank it and a local build then outranked the release.
- To release: bump the version, merge to `main`, run `scripts/release.sh "What changed"` from an up-to-date `main`. It runs the unit tests, archives, exports with Developer ID, notarises and staples the app, zips it (Sparkle's update download) and signs the zip for Sparkle, builds `Hither.dmg` (the download people click: Hither on the left, an Applications shortcut on the right, in a Finder window styled by AppleScript over a HiDPI background from `scripts/make-dmg-background.py`; the first run asks to let Terminal control Finder), then signs, notarises and staples it, writes `appcast.xml`, and creates the GitHub release with `Hither.dmg`, `Hither.zip` and `appcast.xml`. `--build-only` does everything except publish.
- Notarisation uses `private_keys/AuthKey_H4THVVDRTA.p8` (git-ignored, copied from Gloaming). Signing uses "Developer ID Application: William Warby (57KPKGV2SY)". Never commit keys.
- Sparkle: `SUFeedURL` is `releases/latest/download/appcast.xml`; EdDSA private key in the login Keychain (`generate_keys --account hither`); public key is `SUPublicEDKey` in `project.yml`. Losing the private key means installed copies can never update; William keeps a backup (`generate_keys --account hither -x <file>`).
- Everything builds locally. No GitHub Actions.
- `scripts/install.sh scratch/release/Hither.dmg` (or `.zip`) copies the app into /Applications and launches it.
- Install location: /Applications (or ~/Applications). Up to 2026.12.3 Hither installed itself into `~/Library/Application Support/Hither/Hither.app`; `InstallLocation`/`SelfInstaller` move those copies across: a legacy copy (updated in place by Sparkle) copies itself to Applications and relaunches, and any non-legacy copy that finds the legacy app quits it, re-registers the login item and deletes the app (not the folder: `link.json` and other state live there). Keep this until no 2026.12.3-or-older copies can be left.
- The website is `docs/` (GitHub Pages, `hither.wwarby.com`, Cloudflare CNAME to wwarby.github.io). `scripts/make-icon.py` renders the app icon and the site's images.

## Disk hygiene

- All output lives under `scratch/` (git-ignored). `scripts/clean.sh` is a dry run; `--apply` deletes; `--deep` also deletes the build folders. Run `scripts/clean.sh --apply` at the end of any task that built or tested.

## Logs

`~/Library/Logs/Hither/Hither.log` (menu › Show Log), and `log stream --info --predicate 'subsystem == "com.wwarby.hither"'`.
