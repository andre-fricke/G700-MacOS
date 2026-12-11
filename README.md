# G700 Mac

A standalone macOS editor for the Logitech G700's onboard profiles, using the 046d:c531 USB receiver. Windows software is not required.

## Usage

1. Open `G700 Mac.app` and connect the G700 receiver directly to your Mac.
2. Enable **G700 Mac** in **System Settings → Privacy & Security → Input Monitoring**, then reopen the app.
3. If Karabiner-Elements has exclusive access to the receiver, temporarily turn off **Devices → USB Receiver (Keyboard) → Modify events**. Turn it back on after editing. Other devices are unaffected.
4. Move the mouse and click **Read from Mouse**. Existing enabled profiles are read and backed up automatically.
5. In **Buttons**, edit the 13 assignments: mouse buttons 1–16, keyboard shortcuts, F1–F24, media controls, DPI switching, and profile switching. **Keep Existing** preserves existing macros and unsupported assignments. Creating new action-sequence macros is not supported.
6. In **DPI**, edit the five stages. X and Y control sensitivity separately; use equal values for equal sensitivity in both directions. Set both values to 0 to disable a stage. The existing default stage must remain enabled. Values are rounded to the nearest supported resolution.
7. **Save to Mouse** writes only the selected profile, then verifies all 512 bytes and the CRC. Keep the receiver connected and the mouse awake until it finishes.

To switch DPI using a mouse button, assign **Cycle DPI**, **Increase DPI**, or **Decrease DPI**. Settings remain stored on the mouse; this app does not need to stay open. Key names refer to USB key positions; the active macOS keyboard layout determines the character.

## Backup and recovery

**Backups** opens `~/Library/Application Support/G700 Mac/Backups`. A new verified backup is created before each write. **Load Backup…** first opens a backup in the editor for review; click **Save to Mouse** to apply it.

If saving is interrupted, the app attempts to restore the previous profile automatically. If this fails, **File → Restore Backup Directly…** can restore a profile even when reading the mouse is unsuccessful. Select the appropriate JSON backup created earlier.

Existing enabled profiles are supported. The app does not create or delete profiles. Nonzero profile offsets are rejected. The profile directory, firmware, metadata, and existing DPI LED patterns are preserved.

Existing backup files remain compatible with the English version.

## Build and test

```sh
zsh build.sh
zsh test.sh
```

Requires macOS 13 or later and Xcode Command Line Tools. No third-party dependencies. The built app is signed locally with an ad hoc signature. After rebuilding, you may need to remove the previous Input Monitoring entry and add the current app again.

Offline tests cover DPI encoding, preservation of unrelated profile bytes, button assignments, backups, write verification, rollback after a simulated transfer interruption, rejection of stale profiles, and recovery of a damaged profile. Hardware verification with this editor's own macOS permission entry is still pending; the editor has not yet changed any hardware settings during development.

Protocol references: [libratbag G700 receiver and DPI calibration](https://github.com/libratbag/libratbag/blob/master/data/devices/logitech-g700-wireless.device), [HID++ profile format](https://github.com/libratbag/libratbag/blob/master/src/hidpp10.c). The Swift implementation uses HID++ communication previously verified locally.
