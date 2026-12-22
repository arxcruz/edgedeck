# Changelog

What changed in each EdgeDeck release. Downloads are on the
[Releases](https://github.com/arxcruz/edgedeck/releases) page.

## Unreleased

- **AI Quotas** shows live numbers for Claude, Codex and Gemini (Antigravity), even when they aren't
  running or were used on another machine. EdgeDeck asks each tool's own program every 5 minutes while
  the widget is on screen; before, it only knew what the tool last left on disk, so Codex could read
  **0% reset** for days. Each tool now has a card with its plan, **% left**, a countdown to the reset and
  a tick showing whether you're using it faster than it lasts. When the widget is too
  small for every card, swipe up or down (or use the arrows) for the rest.

- **AI Quotas** grows with its widget, like the Launcher's buttons: on Separate or the back of Tap to
  flip, a bigger widget gets bigger cards, text and bars (up to 2.5×).

- **AI Quotas** keeps Codex and Gemini (Antigravity) on screen when they aren't running. Before, every
  quota row vanished an hour after its tool last ran, so in practice only Claude ever showed. If a tool
  can't be asked (offline, signed out), its last reading stays: a limit whose reset time has passed reads
  **100% left**, and a reading more than an hour old is dimmed with its age (**4d ago**).
  Disconnecting Codex hides its row; Antigravity's unused "Other" bucket is no longer shown. In the
  Together layout only the rows that fit are shown, so Sessions keep their room.

- **AI Agents** shows headless runs: `codex exec` and `agy -p` get a working row while they run, and the
  row clears when they finish. Before, a run without a terminal never appeared unless the desktop app
  was open. Codex and Antigravity rows now use each app's own icon instead of "Cx" and "Ag".

- **Now Playing** no longer gets stuck on "Now Playing isn't available on this macOS version". If the
  media helper died a few times in a row (macOS media services restarting, sleep and wake), EdgeDeck
  gave up until it was relaunched. Now it says **Now Playing stopped responding. Retrying…**, tries
  again every 30 seconds and recovers by itself. The macOS message only shows when macOS really has
  removed the calls Now Playing uses.

## 0.4.0 — 2026-12-13

- **Notifications** says why it is empty when it can't read macOS: **Allow Accessibility to see
  notifications**, **Notification Center isn't running**, or **Can't read macOS banners (macOS may have
  changed)**, instead of "No notifications". Before, a macOS update that changed how banners are laid
  out would have looked like a quiet day.

- **Temperature** and **Fans** say why they have no reading (*This Mac doesn't report it*, *No believable
  reading*, *Can't read this Mac's sensors*) instead of only "Unavailable", and show **Not reported** for
  a CPU or GPU sensor missing on its own. At launch the log lists the chip and the sensors found, so a
  new Mac that EdgeDeck can't read yet can be supported from one log line.

- **Clearer when macOS stops allowing the Edge fixes:** Keep Edge at 2560×720 and Turn Edge Off use
  private macOS calls. At launch EdgeDeck now checks they are still there and writes the result to the
  log. If a macOS update removes them, Settings and the menu say so and point to System Settings →
  Displays → Show all resolutions, instead of a plain "Couldn't". A newer macOS than EdgeDeck was
  tested on is named too.

- **Stocks** and **Currency** now say why a price didn't update: *Offline*, *Rate limited*, *Blocked by
  Yahoo* or *Yahoo changed* show on the Widget instead of only dimming the last price. After a failure
  the Widget retries soon and then ever slower (a rate limit waits as long as Yahoo asks), instead of
  every minute.

- **Turn the Edge off** so it gives off no light at night: a **Turn Edge Off** Control for the
  Launcher, and **Turn Edge Off** / **Turn Edge On** in the menu bar. Touch can't wake it; it stays
  off through sleep and replugging, and quitting EdgeDeck turns it on.

## 0.3.0 — 2026-10-29

- **Fix (Music):** the Albums and playlists tabs no longer stay blank after one empty reply from
  Music: each list keeps loading until it arrives, covers that failed are asked for again, and a
  streamed album gets about 12 seconds to start before the "can't play" message. **Favourite Songs**
  now has a heart cover.

- **Clearer message when another Mac can't be reached:** Grab keyboard and Remote view now say
  whether the connection was blocked on the network (Wi-Fi that keeps devices apart, a VPN or a
  firewall), refused, or unanswered, instead of only asking if EdgeDeck is running there. The
  message stays up for 8 seconds instead of 3.

- **Codex** and **Antigravity** in the **AI Agents** widget: connect them from the Connect view and
  their sessions show beside Claude and OpenCode, with their 5-hour and weekly quotas. Choose how
  quotas show under **Quota layout** in the widget's Editor: together with the sessions, on
  separate **Sessions** / **Quotas** buttons, or **Tap to flip** the whole widget. Claude's plan
  usage now disappears when the saved reading is over an hour old, instead of showing a wrong one.

- **CPU** widget: tap it to flip to the five processes using the most CPU, with their CPU and RAM
  use. It measures every two seconds only while that side is showing on the current page.

- **Stocks** and **Currency** widgets: a Watchlist of Symbols with price and change on the day, and
  the rate of one currency pair (Tap to flip BRL → EUR). Search and add Symbols in the widget's Editor.
  Prices come from Yahoo Finance, every 5 minutes by default (**Settings → Markets**); tap a widget's
  header to update it now. **Alerts**: a price level that makes the widget pulse and raises a Toast
  once the price reaches it.

- **Temperature** and **Fans** widgets: CPU and GPU temperature with a graph, and the speed of each
  fan. Tap Temperature to turn it over between °C and °F; each widget remembers its own side.
  They read the sensors only while one is on the current page.

## 0.2.0 — 2026-10-16

- **Fix:** the **App Windows** and **Mission Control** Controls, and any Button that sends an arrow
  key with a modifier, now work the way the real keys do.
- **Settings window:** Touch, Keyboard, Open at Login, Keep Edge at 2560×720 and config.json
  moved out of the menu bar's submenus into one window on your main screen (**Settings…**, ⌘,),
  with no menus to navigate and every change applied at once. It also covers settings that used
  to need editing config.json: the Edge's display name, the Rail width and the Notifications options.
- **Edge goes back to 2560×720 by itself:** when macOS drops the Edge to 1080p (after a replug,
  wake or KVM switch), EdgeDeck puts it back in its Native mode, with no trip to System Settings.
  Untick **Keep Edge at 2560×720** in **Settings → Display** to leave the resolution alone; if the
  switch fails, Settings says so and offers **Try Again**.
- **Timer** and **Pomodoro** widgets: start a countdown with one tap on a chip, pause and resume
  by tapping the time, and take Rounds of Work and Break. When one runs out it rings: the
  widget pulses, a sound plays and a Toast says which (a button on the Rail during a
  Takeover). Countdowns keep going across restarts and sleep.
- **Lower idle CPU:** the AI agents, Notifications, system stats and Dock badges are looked at
  less often, and only while a widget that needs them is on the Page.

## 0.1.3 — 2026-10-12

- **Grab the keyboard:** with two Macs, type into the app on the Edge using the other Mac's
  keyboard (**Grab keyboard** beside the app; ⌃⌥⌘K on the other Mac takes it back).
- **Bring to Edge works with tmux:** Claude Code running inside tmux in iTerm2 now finds its
  terminal. When something can't be done, the Edge says why instead of nothing happening.
- **Clearer two-Mac setup:** EdgeDeck explains macOS's password prompt before it appears and
  offers to Pair again instead, shows "Waiting for you on …" while the other Mac asks for its
  password, and says when a Mac needs Screen & System Audio Recording.
- **Fix:** touch on the Edge no longer stops while EdgeDeck waits for an answer on the Mac
  (the Pairing code or the password explanation).

## 0.1.2 — 2026-10-11

- **Fix:** tapping into a text field in an Editor could freeze all touch on the Edge.
- Touch checks the Input Monitoring permission up front on macOS versions that need it.

## 0.1.1 — 2026-10-11

- Faster menu bar menu.
- Uses macOS 27's name for the Accessibility permission (Device Control and Data Access).
- First-launch and permission help in the README.

## 0.1.0 — 2026-10-11

- First release: Pages of Widgets for system stats, Notifications, Launcher Buttons, Now
  Playing, Music, World Clock, Weather, Calendar and AI Agents (Claude Code and OpenCode);
  Guest apps and the Edge player; Remote view between your Macs.
