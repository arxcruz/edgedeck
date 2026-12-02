Saved Notification Center trees for `BannerTreeTests` (ADR 0006).

- `banner-real.json` is **real**: captured on macOS 27 (2026-12-02) with `EDGEDECK_AX_DUMP` while a
  `display notification` banner was on screen. Only the banner's window is kept (the widget windows
  held personal content); the menu bar is the shape of a real one with its items cut down. The banner
  text is a test message.
- `banner.json`, `banner-renamed.json` and `no-banner.json` are **hand-written** variations of it:
  a second banner, the same banner with the identifiers renamed (to stand for a macOS that changed
  them), and a screen with only widget windows and the menu bar.

To capture another real one: show a notification, then run

    EDGEDECK_AX_DUMP=/tmp/tree.json /Applications/EdgeDeck.app/Contents/MacOS/EdgeDeck

(the terminal needs Accessibility; quit EdgeDeck first), read `/tmp/tree.json` and replace anything
personal (banner text, widget contents) before committing it here.
