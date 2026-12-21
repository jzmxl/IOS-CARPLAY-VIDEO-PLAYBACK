# Building and installing DrivePlay (proof of concept)

## Requirements

- MacBook with **Xcode 26.4 or newer** (Xcode 27.x recommended; the CarPlay target needs the iOS 26.4+ SDK)
- Homebrew (to install XcodeGen), or install XcodeGen yourself
- For the sideload build: your existing AppDB account with the UDID Registrations signing identity
- For the CarPlay build: your own Apple Developer Program team **with an approved CarPlay Video entitlement**

## 1. Get the code and generate the project

```bash
git clone https://github.com/jzmxl/IOS-CARPLAY-VIDEO-PLAYBACK.git
cd IOS-CARPLAY-VIDEO-PLAYBACK
git checkout claude/inspiring-einstein-xu6o95
./scripts/bootstrap.sh        # checks Xcode, installs XcodeGen, writes DrivePlay/DrivePlay.xcodeproj
```

## 2. Build an unsigned IPA for AppDB (sideload build)

```bash
./scripts/build_ipa.sh                 # -> build/DrivePlay-unsigned.ipa
```

Upload `build/DrivePlay-unsigned.ipa` to AppDB (*My Apps → upload IPA*), then install it with your
UDID Registrations signing identity, as with any other sideloaded IPA. AppDB signs it with your profile.

### Notes for UDID Registrations and AppDB

- AppDB can only give the app the entitlements that are **in your profile**. The sideload build requests none, so it
  installs with any development or ad-hoc profile that includes your iPhone's UDID.
- If AppDB asks for a bundle ID and your profile is a wildcard (`TEAMID.*`), any ID works. The default is `com.driveplay.app`.
- Do **not** upload the `DrivePlayCarPlay` IPA to AppDB. Your profile lacks `carplay-video`, so iOS will refuse to launch it,
  or AppDB will strip the entitlement. Either way it can't appear in CarPlay.
- Check your profile at any time: `./scripts/inspect.sh "Development 2.mobileprovision"`.

## 3. In-car test (sideload build)

1. Park the car and connect wireless CarPlay.
2. On the iPhone, open DrivePlay. Go to **Library → Import** and pick an MP4 from the Files app.
3. Play it. On the **Player** tab, tap the AirPlay button and take a screenshot of the list.
4. If the car is listed as a video destination, select it. **Video output** should say *ACTIVE*.
5. On the **Diagnostics** tab, tap ↻, then the copy button, and paste the result into our conversation.

The log records the audio route (for example `CarAudio`/`AirPlay` ports), whether iOS reports other AirPlay routes,
every scene role iOS offers the app, and every AVPlayer external-playback change.
To stream the log live on your Mac, connect the iPhone by cable, open Console.app, and filter on `subsystem:com.driveplay`.

## 4. CarPlay build (after you have the entitlement)

1. In developer.apple.com → Certificates, Identifiers & Profiles:
   - Create an **explicit App ID**, e.g. `com.<yourname>.driveplay`, and enable the **CarPlay Video** capability.
     The capability appears only after Apple approves your request at developer.apple.com/contact/carplay.
   - Create a **manual iOS App Development** profile for that App ID that includes your iPhone. Download it.
2. In `DrivePlay/project.yml`, change `PRODUCT_BUNDLE_IDENTIFIER` for `DrivePlayCarPlay` to your App ID. Run `./scripts/bootstrap.sh`.
3. Open `DrivePlay/DrivePlay.xcodeproj`. Select the **DrivePlayCarPlay** target. In *Signing & Capabilities*, set
   *Code Signing Allowed* to Yes (Build Settings), turn off automatic signing, choose your team and the profile you downloaded,
   and confirm that the entitlement file `Config/DrivePlay-CarPlay.entitlements` is used.
4. Connect the iPhone and press Run. Then, in the car (parked), DrivePlay should appear on the CarPlay home screen.
5. Optional: test first with Apple's **CarPlay Simulator** ("Additional Tools for Xcode" download), configured to allow video playback.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `bootstrap.sh`: "Xcode is not installed" | Install Xcode, run `sudo xcode-select -s /Applications/Xcode.app` |
| Compile error on `CPPlaybackConfiguration.Action(rawValue: 0)!` | Replace it with the "play" case that Xcode autocompletes after `CPPlaybackConfiguration.Action.` (see the comment in `CarPlaySceneDelegate.swift`) |
| Other compile errors | This code was written without access to the iOS SDK and has not yet been compiled. Paste the errors into our conversation and I'll fix them |
| App crashes immediately after AppDB install (CarPlay build) | Expected: the profile lacks `carplay-video`. Use the sideload build |
| Video plays on the phone only | The car's video receiver isn't reachable from the normal AirPlay picker (expected without the entitlement). See PHASE1 §5 |
| MKV/AVI shows an orange badge and won't play | AVPlayer can't open those containers. Use MP4/MOV, or Jellyfin/Emby transcoding (Phase 3) |
| CarPlay screen blank with the CarPlay build | Known iOS 26 issue when the entitlement is present but the head unit doesn't support video (Apple forum 843374) |
| Stopped working after an iOS update | iOS 27.2 is reported to have broken CarTV's car video. Note the iOS version from Diagnostics and send the log |
