# PadLink

A Sidecar-style second screen for Windows on an iPad.

- `windows/`: tray app (C#). One-time setup installs the streaming engine
  ([Apollo](https://github.com/ClassicOldSong/Apollo), GPLv3), sets it to Quick Sync,
  and shows a one-time QR code for pairing.
- `ios/padlink.patch`: changes on top of [moonlight-ios](https://github.com/moonlight-stream/moonlight-ios) (GPLv3):
  QR pairing, straight-to-desktop on open, a virtual second screen at the iPad's resolution, direct touch.

Builds: `padlink-windows` and `padlink-ios` workflows. Downloads are kept for 3 days.
