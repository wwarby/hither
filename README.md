<p align="center"><img src="App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png" width="160" alt="Hither icon"></p>

# Hither

A free, open-source macOS menu bar app that pulls your Magic Keyboard (and Magic Mouse) onto the Mac you're using, and off the other one. When the other Mac is asleep, off or gone to work with your keyboard, it tells you the quickest way to get it back.

> **Use at your own risk.** Hither forgets Bluetooth pairings through a private IOBluetooth method. It's built for its author's own use and published as is, with no warranty.
>
> **Support is best endeavours only.** If you find a bug or need help, [raise an issue](https://github.com/wwarby/hither/issues). I'll look when I can, but there's no guarantee it will be answered or fixed.

**Download:** [Hither.dmg](https://github.com/wwarby/hither/releases/latest/download/Hither.dmg) · **Website:** [hither.unreasonablypopular.com](https://hither.unreasonablypopular.com)

## Using it

1. Download Hither.dmg on **both** Macs, open it, and drag Hither to Applications. Open it from Applications: a keyboard appears in the menu bar (there's no Dock icon), it starts at login, and it asks for Bluetooth and Local Network permission.
2. Pair your keyboard (and mouse) once with **each** Mac in **System Settings › Bluetooth**, the usual way. macOS doesn't let apps search for a keyboard they've never seen, so this one step is yours; Hither knows it from then on.
3. On whichever Mac you're at, click the keyboard in the menu bar and choose **Bring Both Here**, or just the keyboard or the mouse. If the other Mac has them and is awake and linked (below), they come straight over. If it's asleep, off or away, Hither keeps trying and opens **Help Me Connect It…**, which usually means switching the keyboard off and on, or a few seconds on its cable.
4. **Optional:** to take them from the other Mac while it's awake too, link the two Macs once. Choose **Other Mac › Link Your Other Mac…** on both, check they show the same six-digit number and click **Link** on both. If they can't find each other, use a code instead.

**If it doesn't come over by itself**, Hither opens **Help Me Connect It…** (also in its menu): a short list of things to try, in order, worded for what Hither knows about your other Mac, while it keeps trying. The last resort always works: a few seconds on the keyboard's cable pairs it to this Mac, even if the other Mac went off to work with it.

**Quit it by accident?** Open Hither again from Spotlight or Applications. It keeps itself up to date.

**Uninstall:** choose **Quit Hither** from its menu (your keyboard and mouse stay where they are), then drag Hither from Applications to the Bin. Optionally delete `~/Library/Application Support/Hither`, `~/Library/Preferences/com.wwarby.hither.plist` and `~/Library/Logs/Hither`.

**Upgrading from 2026.12.3 or earlier**, which installed itself into `~/Library/Application Support/Hither`: nothing to do. The update moves Hither into Applications, deletes the old copy and moves the login item across.

Also: `open -g hither://pull`, `hither://send` and `hither://release` for Shortcuts, Raycast or a hotkey tool.

## Why switching is hard, and how Hither does it

- **A Magic Keyboard, Mouse or Trackpad keeps one pairing.** While the Mac it's paired with can be reached, it ignores every other Mac, and a sleeping MacBook can still be reached. So the Mac that has it must forget it before another Mac can pair it. The new Mac can't take it by force.
- **A keyboard that's been let go goes quiet after about 30 seconds** (measured on macOS 27): it then ignores every Mac until it's switched off and on, and a key press doesn't wake it. So letting go when a Mac sleeps, which sounds like the answer, means switching the keyboard off and on after almost every sleep, even to keep using the same Mac. It's a menu option (**Let Go When This Mac Sleeps or Shuts Down**), off by default.
- **So the reliable paths are:** both Macs awake and linked (one click, a few seconds), or, when the other Mac is asleep, off or away, switching the keyboard off and on or plugging in its cable, which Hither's guide tells you when it's needed.
- **When both Macs are awake**, the one you're at has to ask the other to let go, which is the only thing linking is for. It asks over the local network *and* directly over Bluetooth LE at the same time, so a VPN, a firewall or a guest network on a work Mac doesn't stop it. Messages are signed with a key the two Macs agreed when you linked them, so nobody else nearby can make your Mac drop its keyboard (and then pair it themselves). Linking nearby uses a fresh Curve25519 key exchange and a six-digit number to compare, like Bluetooth's own pairing check; the typed code is the fallback.
- **Pairing a device that's free takes a second or two**, with no PIN. Hither pages each device in turn, fast for a minute and then more slowly for 15, so a keyboard that dozed off joins as soon as you press a key.
- **Every Bluetooth change runs in a fresh helper process** (`hither-bt`). IOBluetooth inside a long-running app goes stale when `bluetoothd` restarts, and then silently pairs nothing. A fresh process always sees the daemon as it is.
- **Never `openConnection` on an unpaired device**: on macOS 26+ that makes `bluetoothd` start its own pairing and show a dialog. Hither pairs with `IOBluetoothDevicePair`, which is handled silently.
- **If a Mac crashes or loses power while holding the keyboard**, nothing could let go. Switch the keyboard off and on and pull again.

## Building

```bash
xcodegen generate
(cd Core && swift test --scratch-path ../scratch/core-build)
xcodebuild -project Hither.xcodeproj -scheme Hither -configuration Debug -derivedDataPath scratch/DerivedData build
Tests/Functional/functional-test.sh        # real keyboard, real Bluetooth
```

Hither and its website speak 61 languages, following your Mac's (or browser's) own; the Language menu in each picks another. After changing any wording, `scripts/translations.py` lists what needs translating and checks nothing is missing.

Releases: `scripts/release.sh "What changed"` (see the comments at the top of the script).

## Credits

What's known about how these devices behave comes from the people who measured it first: [monnect](https://github.com/Eimen2018/monnect) (the `openConnection` dialog, stale IOBluetooth state, timings), [LidRelay](https://github.com/karanb192/lidrelay) and [Magic Switch](https://github.com/MegaManSec/magic-switch) (release on sleep), [Magic Handoff](https://github.com/AnthonyFQ14/magic-handoff), and [blueutil](https://github.com/toy/blueutil) (the `-remove` unpair). No code was copied.

## Licence

[MIT](LICENSE)
