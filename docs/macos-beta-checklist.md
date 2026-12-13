# Checking a new macOS version

EdgeDeck leans on four things Apple doesn't promise to keep ([ADR 0002](adr/0002-private-display-mode-api.md),
[0003](adr/0003-private-smc-for-sensors.md), [0004](adr/0004-yahoo-finance-for-quotes.md),
[0006](adr/0006-notifications-from-the-accessibility-tree.md)). Run this on each new macOS beta and major
release, with the Edge plugged in. It takes about five minutes.

1. **Launch log.** Run `/usr/bin/log show --last 5m --predicate 'process == "EdgeDeck"'` and look for
   `private display calls: all present`, a `sensors:` line with the chip's CPU, GPU and fan counts, and
   `reading Notification Center`. Any other `private display calls:` line names the missing call.
2. **Display.** Unplug and replug the Edge. It returns to 2560×720 without a trip to System Settings, and
   Settings → Display shows no error.
3. **Temperature and Fans.** Both show readings. "Not reported" or "Can't read this Mac's sensors" means the
   SMC keys changed; send the `sensors:` log line.
4. **Stocks and Currency.** Prices load with no orange reason on a row. A reason such as "Yahoo changed"
   (the reply no longer parses) or "Blocked by Yahoo" says what went wrong.
5. **Notifications.** Run `osascript -e 'display notification "test" with title "EdgeDeck"'`. It appears in the
   widget. "Can't read macOS banners" means the Accessibility tree changed: relaunch with
   `EDGEDECK_AX_DUMP=<file>` set while a banner is on screen, delete anything personal from the dump, and add it as a fixture under
   `Tests/EdgeNotificationsTests/Fixtures`.
6. **Turn Edge Off / On** from the menu bar. It goes dark and comes back.

Add `macOS <version>` to `PrivateDisplayAPI.verifiedMajorVersions` only after all six pass.
