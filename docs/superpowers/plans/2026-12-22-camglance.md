# CamGlance Implementation Plan

**Goal:** an installable IPA that puts Home Assistant / Frigate snapshots, events and ring alerts on CarPlay.
**Architecture:** `Core` is plain Swift, unit-tested on Linux. `Shared` holds iOS code used by the app and widget. `App` and `Widget` are thin on top. A mock Home Assistant server drives end-to-end tests in the simulator.
**Tech Stack:** Swift 5 mode, SwiftUI, WidgetKit, ActivityKit, AppIntents, XcodeGen, GitHub Actions.
**Spec:** `docs/superpowers/specs/2026-12-22-camglance-design.md`

## Review focus
1. App group missing after signing: widget works from the setup code, alert uses its embedded picture.
2. Sensor goes `unavailable` then `on`, or Home Assistant restarts: no false ring.
3. Camera offline: last picture stays, with its time, and an explanation.
4. Connection drops while driving: reconnects, and shows a ring missed in the gap.
5. Login page or wrong address instead of Home Assistant: a clear message, and the token is not sent to another host.

## Tasks
- [x] 1. Core: server address rules, JSON, states, camera discovery, events, history, socket messages, alert rules, setup code, profile parsing. Tests first for each.
- [x] 2. Shared: storage with app group lookup, image shrinking, HTTP client, socket, event loading.
- [x] 3. Widget extension: camera widget, events widget, Live Activity.
- [x] 4. App: setup, cameras, live view, events, Drive Mode, Shortcuts actions.
- [x] 5. CI: unit tests, mock server, simulator tests with screenshots, IPA build, checks, release.
- [x] 6. Install guide.
