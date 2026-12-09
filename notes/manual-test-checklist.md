# Manual test checklist

Run before each release, with the release build installed on **both** Macs
(personal MacBook Air "Air", work MacBook "Work"), linked to each other.
`Tests/Functional/functional-test.sh` covers the single-Mac basics; run it first.
Each item: note the seconds from the menu's "connected in N s" line.

## Install
- [ ] Download Hither.dmg in Safari and open it: styled window, Hither on the left, Applications on the right, no toolbar. Drag to Applications, open from there: no Gatekeeper warning, no Dock icon, keyboard icon in the menu bar, listed in Login Items.
- [ ] Upgrade from 2026.12.3 (installed in `~/Library/Application Support/Hither`): Check for Updates installs the new version, which moves to /Applications, deletes the old app (link.json stays, still linked) and is the one in Login Items.
- [ ] Bluetooth permission prompt appears once; Local Network prompt appears once (macOS 15+).
- [ ] Launch at Login is ticked; log out and in: it starts.
- [ ] Opening a second copy quits the second copy.

## Linking
- [ ] Unlinked: with the other Mac asleep, Bring Both Here works. With it awake, it doesn't (expected), and Let Go there makes it work.
- [ ] Both: Other Mac › Link Your Other Mac…. Each finds the other within a few seconds and shows the same six-digit number. Link on one: the other says "Clicked Link on …". Link on the other: both say "Linked with …", and both menus say "Linked to …".
- [ ] Close the window on one Mac before clicking Link: nothing is saved, and the menu still says what it said before.
- [ ] Wi-Fi off on Work: they still find each other over Bluetooth.
- [ ] Use a Code Instead: Show a Code on Air, press Cancel: Air is not linked. Show again, type it on Work (letters go upper case, dashes appear, it links when complete). Both say "Linked with …".
- [ ] A wrong code on Work: after about 20 s, "No Mac answered with this code… Nothing was saved."
- [ ] Unlink, then open Link Your Other Mac… again: it starts on the nearby screen, not an old code.
- [ ] Work's Devices menu lists Air's keyboard even if Work has never paired it.

## Switching, both awake
- [ ] Keyboard on Work. On Air: Bring Keyboard Here. Arrives in under 5 s without touching it.
- [ ] Back again from Work. Same.
- [ ] Turn Wi-Fi off on Work (Bluetooth route only): pull from Air still works; Other Mac says "over Bluetooth".
- [ ] Connect Work to its VPN: pull still works.
- [ ] "Send to …" on the Mac that has it: it lands on the other Mac by itself.

## The other Mac asleep or off (the point of Hither)
- [ ] Keyboard on Work. Close Work's lid (sleep). On Air: pull. Arrives in a few seconds.
- [ ] Open Work's lid: Work does *not* take it back (Air holds it). Work's menu shows "on Air".
- [ ] Keyboard on Work. Shut Work down. On Air: pull. Arrives.
- [ ] Start Work up again: it doesn't take the keyboard from Air.
- [ ] Keyboard on Air, Work asleep. Close Air's lid, open it again: the keyboard comes back to Air by itself in a few seconds.
- [ ] Clamshell (Air on an external display, lid shut): sleep from the Apple menu, then press a key on the Magic Keyboard: Air wakes (keyboard kept).
- [ ] Kill Hither on Work (`kill -9`) while it holds the keyboard, close Work's lid. On Air: pull. After ~25 s the menu says to switch the keyboard off and on; do it; it arrives.

## Sleepy devices
- [ ] Leave the keyboard untouched for 10 minutes, then pull from the other Mac: menu asks for a key press after ~8 s; press one; it arrives.
- [ ] Switch the keyboard off, pull, switch it on a minute later: it arrives without another click.

## Updates
- [ ] Check for Updates… says it's up to date (or offers the newer release).
- [ ] Report an Issue… opens github.com/wwarby/hither/issues; hovering it
      shows the best-endeavours note.
