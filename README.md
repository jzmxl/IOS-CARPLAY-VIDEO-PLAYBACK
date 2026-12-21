# DrivePlay

An independently developed media player for iPhone that targets **native CarPlay video while parked**, using
Apple's documented CarPlay video API (iOS 26.4+). It needs no subscription, no time limits and no extra hardware.

**Status: Phase 2 proof of concept.** It has not yet been compiled or tested in a car. Read these first:

- [`docs/PHASE1_INVESTIGATION.md`](docs/PHASE1_INVESTIGATION.md): CarTV IPA analysis, how CarPlay video actually works,
  the entitlement blocker, and answers to all 14 research questions, with sources.
- [`docs/INSTALL.md`](docs/INSTALL.md): build, AppDB install, in-car test and troubleshooting.

## Quick start (Mac)

```bash
./scripts/bootstrap.sh          # Xcode check + XcodeGen + project generation
./scripts/build_ipa.sh          # build/DrivePlay-unsigned.ipa  -> upload to AppDB
./scripts/inspect.sh "Development 2.mobileprovision"   # what your profile really grants
```

## Layout

```
DrivePlay/project.yml            XcodeGen spec (targets: DrivePlay, DrivePlayCarPlay)
DrivePlay/Config/                Info.plist (scene manifest), entitlements for each target
DrivePlay/Sources/App            app delegate, phone + external-display scenes
DrivePlay/Sources/CarPlay        CarPlay template scene, CPPlaybackConfiguration (.video)
DrivePlay/Sources/Playback       shared AVPlayer (AirPlay video enabled), resume/history store
DrivePlay/Sources/Library        Files-app import, thumbnails
DrivePlay/Sources/Diagnostics    entitlement/profile/route probe, log (also in Console.app)
DrivePlay/Sources/UI             SwiftUI: Library, Player, Diagnostics
tools/inspect_ipa.py             read-only IPA / .mobileprovision inspector (Python 3 stdlib)
scripts/                         bootstrap, build, inspect
```

## Safety

DrivePlay never draws video on the car display itself. Video reaches the car only through iOS's CarPlay video and AirPlay
routes, and iOS and the vehicle enforce parked-only playback there. No private APIs are used.
