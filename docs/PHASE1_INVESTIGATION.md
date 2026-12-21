# DrivePlay — Phase 1 technical investigation

Date: 21 December 2026. Target: iPhone on iOS 27.0.1, Geely Starray Ultra (UK), wireless CarPlay.

Every finding is labelled:

- **VERIFIED**: I checked it directly. Either I parsed it from the CarTV IPA with `tools/inspect_ipa.py`, or Apple documentation or Apple developer-forum staff answers state it.
- **REPORTED**: a secondary source (press or a third-party README) says it. I could not confirm it myself.
- **HYPOTHESIS**: my inference from the evidence. It has not been tested.

---

## 1. Bottom line

1. **CarTV uses Apple's public CarPlay video system. It does not use a hack.** CarTV has the restricted
   `com.apple.developer.carplay-video` entitlement, which Apple granted to the developer's team (VERIFIED in its code signature).
   It shows a CarPlay template UI. Its video player is an AVPlayer, and iOS sends that player's output to the car
   over the **AirPlay video route** that "video in car"-capable head units provide when the car is parked (VERIFIED from strings and symbols).
2. **Your Geely supports this.** CarTV's video works on your car, so the head unit reports
   `CPSessionConfiguration.supportsVideoPlayback == true`. Apple only shows video-entitled apps on cars with this capability
   (HYPOTHESIS, strongly supported: CarTV shows "This car doesn't support AirPlay video playback" when the flag is false).
3. **The blocker is the entitlement, not the code.** iOS only lets an app use CarPlay video when the
   provisioning profile that signed it grants `com.apple.developer.carplay-video`. Apple adds that entitlement only to an
   **Apple Developer Program team** whose request it approves (VERIFIED: Apple docs). Your UDID Registrations profile (VERIFIED, §3) belongs to
   someone else's team and grants no CarPlay keys. You cannot add entitlements to it, and AppDB cannot add them either.
4. **There is no free, legitimate way to get `carplay-video`** that I could find. The closest viable route is your own
   Apple Developer Program membership (paid yearly) plus an approved CarPlay Video entitlement request (§4).
5. **One free experiment is still worth running.** Build A of the proof of concept checks whether your car's video
   receiver appears in the ordinary AirPlay picker while parked. If it does, DrivePlay can send video to it without any
   CarPlay entitlement. You report that conventional AirPlay doesn't work, so I expect this to fail. It is cheap to confirm with the diagnostics build.

---

## 2. CarTV 1.1.6 IPA: what I verified

I parsed the file with `python3 -I tools/inspect_ipa.py ipa com.lyntra.player_v1.1.6_und3fined.ipa`. Nothing from the IPA was executed.

| Item | Result | Status |
|---|---|---|
| Bundle ID / name / version | `com.lyntra.player`, CarTV, 1.1.6 (build 56) | VERIFIED |
| Minimum iOS | 18.0 (`MinimumOSVersion` = 18; LC_BUILD_VERSION minos 18.0) | VERIFIED |
| Built with | iOS SDK 26.5, Xcode 26.6 (DTXcode 2660) | VERIFIED |
| Architecture | arm64 only | VERIFIED |
| Encryption | `LC_ENCRYPTION_INFO_64 cryptid = 0` (decrypted copy; `Payload/decrypt.day` marker present) | VERIFIED |
| Team | `XQ8SUTV36H` (CodeDirectory team ID) | VERIFIED |
| Video engine | `MobileVLCKit.framework` (org.videolan.mobilevlckit) embedded. FFmpeg/libavcodec strings present | VERIFIED |
| Other SDKs | Facebook SDK (FBSDKCoreKit, FBAEMKit), Adjust, StoreKit, Umeng analytics strings | VERIFIED |
| Extensions | `ScreenRelay.appex` (ReplayKit broadcast upload, used for mirroring), `CastWidgetExtension.appex` (WidgetKit) | VERIFIED |
| Local network | `NSBonjourServices = _lyntracast._tcp`; `NSAllowsArbitraryLoads = true`; SSDP/UPnP code | VERIFIED |

### 2.1 Code-signature entitlements (main binary)

```xml
com.apple.developer.carplay-video      = true
com.apple.developer.carplay-audio      = true
com.apple.developer.networking.multicast = true
com.apple.developer.associated-domains = [applinks:qece.adj.st]
aps-environment = production
application-identifier = XQ8SUTV36H.com.lyntra.player
```

The earlier report's entitlement list is **correct**. It also has associated domains and push notifications.
The extensions carry no CarPlay entitlements.

### 2.2 Scene manifest

| Role | Delegate |
|---|---|
| `UIWindowSceneSessionRoleApplication` | `CarTV.LyntraSceneDelegate` |
| `CPTemplateApplicationSceneSessionRoleApplication` (class `CPTemplateApplicationScene`) | `CarTV.LyntraCarPlaySceneDelegate` |
| `UIWindowSceneSessionRoleExternalDisplay` + `…ExternalDisplayNonInteractive` | `CarTV.LyntraExternalDisplaySceneDelegate` |

All three delegates named in the earlier analysis are **VERIFIED**.

### 2.3 How CarTV gets video onto the CarPlay screen

These are the binary's own log strings and Objective-C/Swift symbols (VERIFIED as present). How they connect is my reading of them.

- **CarPlay session and capability check:** `CPSessionConfiguration`, `supportsVideoPlayback`,
  `"LYNTRA car session: supportsVideoPlayback=%@ ownWindow=%@"`, `"In-car video requires iOS 26.4+"`,
  `"This car doesn't support AirPlay video playback"`.
- **Apple's video-item API:** `CPPlaybackConfiguration`, selector
  `initWithPreferredPresentation:playbackAction:elapsedTime:duration:` (the iOS 26.4 API).
- **Video path: AVPlayer over the system AirPlay video route.** It uses `setAllowsExternalPlayback:`, `isExternalPlaybackActive`, and log lines such as
  `"system AirPlay video (template session)"`, `"LYNTRA car video: externalPlaybackActive="`,
  `"LYNTRA car video: re-arming external playback"`, `"LYNTRA car video route: "` and `"LYNTRA car_route ts="`.
- **How VLC-only formats reach the car (the "soft relay"):** `"LYNTRA soft relay: enter (system car video route)"`,
  `"LYNTRA local file failed on car video route, retrying via soft relay"`, `"libvlc symbol missing"`,
  `VTCompressionSession`, `AVAssetWriter` + `AVAssetWriterDelegate`, low-latency HLS tags
  (`#EXT-X-PART…part_%d_%d.m4s`, `#EXT-X-SERVER-CONTROL:CAN-BLOCK-RELOAD=YES`), `127.0.0.1`, `/mirror/index.m3u8`.
  CarTV decodes MKV and other formats with libVLC, re-encodes the frames with VideoToolbox, and writes fMP4 low-latency HLS
  segments with AVAssetWriter. It serves those segments from a localhost HTTP server and plays them with AVPlayer, so iOS can send them over the AirPlay video route.
- **Car window path:** the delegate selector signature with a `CPWindow` argument
  (`templateApplicationScene:didConnectInterfaceController:toWindow:`), plus `carWindow`,
  `"LYNTRA didConnect (with window %@)"` / `"(no window)"`, `LyntraCarWindowHost`, `LyntraCarWindowRetirement`,
  `"reason=car_window_available"`. CarTV handles the case where iOS gives it a CarPlay window it can draw into.
  HYPOTHESIS: some iOS 27.0.x builds gave video-entitled apps a `CPWindow`, and that is what later iOS versions removed (see §5).
- **Screen mirroring** is optional: a ReplayKit broadcast extension sends the screen through the same HLS relay.
- **Payment and trial logic** exists (`ProGate`, `free minutes exhausted`, keychain trial counters). I noted it only to
  confirm it is separate. I did not analyse it further, and DrivePlay shares no code with CarTV.

**Answer to brief Q1/Q2:** CarTV uses public CarPlay APIs (template scene + iOS 26.4 `CPPlaybackConfiguration`) with
AVFoundation's AirPlay external playback. It relies on the restricted `carplay-video` entitlement. External-display scenes are an
extra route, not the main mechanism. I found no use of private CarPlay frameworks. The `dlopen`/`dlsym` calls are
used to bind libVLC symbols.

---

## 3. Your provisioning profile (`Development 2.mobileprovision`): VERIFIED

Parsed with `tools/inspect_ipa.py profile` (device UDID and personal names left out here).

| Field | Value |
|---|---|
| Type | iOS **development** profile (`get-task-allow = true`), not Xcode-managed, 1 provisioned device (your iPhone) |
| Team | `Z5B9F6PC5C`: an **individual's developer team owned by the reseller**, not yours |
| App ID | **explicit** `Z5B9F6PC5C.app.citrine8351.thunder4203` (not a wildcard) |
| Created / expires | 9 Nov 2026 → **9 Nov 2027** (the earlier report was correct) |
| Platforms | iOS, visionOS |
| CarPlay keys | **none**: `carplay-video`, `carplay-audio` and every other `carplay-*` key are absent |
| Notable grants | increased-memory-limit, extended-virtual-addressing, increased-debugging-memory-limit, app groups (5), iCloud, push (development), Network Extension (all types), HealthKit, HomeKit, Family Controls, NFC, Siri, Wi-Fi Aware, WeatherKit, Sign in with Apple, associated-domains `*`, `coremedia.hls.low-latency`, keychain groups `Z5B9F6PC5C.*` |
| Not granted | `networking.multicast` (which CarTV has; only needed for LAN casting/SSDP discovery, not playback) |

What this means:
- Anything AppDB signs with this profile gets **at most** the entitlements above. A `carplay-video` request in the app is
  dropped or makes iOS refuse to launch it. So the sideload build is the only DrivePlay build that can use this profile.
- The App ID is explicit, so AppDB will rewrite DrivePlay's bundle ID to `app.citrine8351.thunder4203`. That is harmless.
- Only the owner of team `Z5B9F6PC5C` could ever request CarPlay for this App ID. You can't, and a reseller has no reason to.
  This confirms §1 point 3.
- Missing multicast only matters for Phase 3 DLNA/UPnP discovery. A Jellyfin/Emby server URL you type in works without it.

## 4. Answers to the 14 research questions

1. **How CarTV plays video on CarPlay:** see §2.3. It uses a CarPlay template app with the `carplay-video` entitlement, and AVPlayer video goes over the
   AirPlay video route that the car exposes while parked. VLC-only formats go through a localhost HLS re-encode relay.
2. **Public APIs, external display or other?** Public CarPlay + AVFoundation APIs, gated by a restricted entitlement.
   External-display scenes are declared but secondary. No private frameworks found.
3. **CarPlay video APIs on iOS 27.0.1:** `com.apple.developer.carplay-video` entitlement; `CPTemplateApplicationScene`;
   `CPSessionConfiguration.supportsVideoPlayback`; `CPPlaybackConfiguration(preferredPresentation:playbackAction:elapsedTime:duration:)`
   (iOS 26.4+) on `CPListItem`, `CPListImageRowItem` and `CPListTemplateDetailsHeader` (via `CPPlayableItem.playbackConfiguration`);
   `CPNowPlayingTemplate` (MiniPlayer new in iOS 27). Video plays through AVKit/AVFoundation. VERIFIED: Apple CarPlay
   "Video" documentation, `CPPlaybackConfiguration` and `CPSessionConfiguration` reference pages, WWDC26 session 212.
   Apple: "CarPlay video apps need to support AirPlay video streaming." In a vehicle, video plays only while parked. When the
   car moves, CarPlay continues as audio ("Integrating your video app with CarPlay").
4. **A free application process?** The request form is free to submit (developer.apple.com/contact/carplay). Apple
   "adds the entitlement to your developer account" if approved. Forum posts from Sep–Oct 2026 report waits of 2–3+ weeks.
5. **Can individuals get it?** Apple's form asks about your organisation and app type. It doesn't exclude individual
   accounts. REPORTED: the open-source personal project `dhohnholt/mycar-tv` says its developer was granted both
   `carplay-audio` and `carplay-video` (Oct 2026) and distributes it to themselves through TestFlight. Approval is at Apple's discretion and is not guaranteed.
6. **Does it need a paid membership?** Effectively yes. The entitlement is attached to an App ID in Certificates,
   Identifiers & Profiles, and only Apple Developer Program members can access that section. Free Apple-ID "personal teams" get no access there and can't
   add managed capabilities. VERIFIED that Apple adds entitlements to the developer account. I found no explicit sentence
   saying "paid membership required", so treat that part as near-certain rather than quoted.
7. **Can an approved entitlement be used with UDID Registrations?** No. An entitlement belongs to the team that requested
   it. UDID Registrations certificates and profiles are issued under the reseller's team. Even if you got approval on your own team, AppDB would
   be signing with the reseller's profile, which doesn't contain it. With your own team you would sign and install yourself
   (Xcode, or TestFlight), and you wouldn't need AppDB.
8. **Another legitimate free signing method?** No method I can find gives `carplay-video`. Free Xcode provisioning has no
   managed capabilities. Enterprise, TrollStore-style or jailbreak methods are either not legitimate for this purpose or
   not available on iOS 27, and some bypass iOS security. I have excluded them.
9. **Open-source CarPlay video apps:** `github.com/dhohnholt/mycar-tv` (IPTV/YouTube, CPPlaybackConfiguration
   `.video`, XcodeGen, built with Xcode 27; REPORTED from its README only, code not reviewed). "YouDash" (YouTube on CarPlay;
   REPORTED by autoevolution). Apple's own sample, "Integrating your video app with CarPlay", requires iOS/Xcode 27.3.
10. **Video architectures without the restricted entitlement:**
    - (a) **AirPlay video picker → car** (no entitlement). Works only if the head unit offers its video receiver as a
      general AirPlay destination. You say it doesn't. PoC Build A tests this precisely while parked.
    - (b) **External-display scene** (no entitlement). Only if iOS presents the car screen as a `UIScreen`. Not expected for
      CarPlay. PoC logs any scene role iOS offers.
    - (c) **CarPlay audio app** (`carplay-audio`): also restricted, also needs approval, and gives audio only.
    - (d) Hardware AI boxes and adapters: excluded by your brief.
11. **Media engine:** **AVPlayer** for anything shown in the car. The AirPlay video route is driven by AVFoundation external
    playback, and Apple's CarPlay video model is built on it. AVPlayer covers MP4/MOV/M4V/HLS with H.264/HEVC/AAC/AC-3 and
    embedded audio/subtitle tracks. MKV/AVI/other codecs need one of three options: Jellyfin/Emby server-side transcode to HLS (simple); a local
    remux to MP4 (needs an MKV demuxer such as libavformat); or CarTV-style libVLC decode → VideoToolbox → localhost HLS
    (complex, CPU-heavy). MobileVLCKit alone can't put video in the car. I recommend AVPlayer plus server-side transcoding first,
    then local remuxing.
12. **iOS 27.0.1 vs later:** REPORTED (Redmondpie, autoevolution, AutoMoto, Dec 2026): iOS 27.2 broke CarTV and APTV car
    video, and the CarTV developer is investigating. The cause isn't public. HYPOTHESIS: 27.2 changed something these
    apps relied on beyond the documented API (for example the `CPWindow`/car-window path, or the localhost relay). Apple's
    official sample needs iOS 27.3, which suggests the documented API continues. **Recommendation:** don't update past
    27.0.1 until DrivePlay's documented-API path has been tested on a later version.
13. **What the Geely's CarTV compatibility tells us:** the Starray Ultra's CarPlay head unit supports Apple's "video in
    car" feature (AirPlay video receiver, at least 1920×1080 required per press reports). DrivePlay would therefore need no
    car-specific work once entitled. It doesn't make the AirPlay picker route (10a) work, because that is a separate path.
14. **Can an independent developer use Apple's parked-video feature?** Yes, through the documented CarPlay video API, but
    only with an approved `carplay-video` entitlement on a paid Apple Developer Program team. iOS and the vehicle enforce
    parked-only playback, and DrivePlay doesn't (and can't) override it.

---

## 5. Recommended path

| Step | Cost | What you get |
|---|---|---|
| A. Install **DrivePlay (sideload build)** through AppDB | free | Local library, player, resume, AirPlay picker, diagnostics. Tests routes 10a and 10b in your car |
| B. Enrol in the Apple Developer Program as an individual | paid, yearly | Your own team, explicit App IDs, ability to request CarPlay entitlements |
| C. Request **CarPlay Video** for `com.<you>.driveplay` at developer.apple.com/contact/carplay | free | If approved: `carplay-video` on your App ID |
| D. Make a manual development profile with that App ID + your iPhone; build **DrivePlayCarPlay** in Xcode | — | DrivePlay on the Geely's CarPlay home screen, with video while parked |

If C is refused, the honest conclusion is that there is no legitimate route to native CarPlay video for a personal app.
The fallback is then the phone-side player (and AirPlay route, if 10a works).

---

## 6. Proof of concept (Phase 2): what is included

See `DrivePlay/` and `docs/INSTALL.md`. Two targets share one codebase:

- **DrivePlay**: no CarPlay entitlement, so your current profile can sign it.
- **DrivePlayCarPlay**: same app plus `com.apple.developer.carplay-video` and the CarPlay template scene. It only
  launches when signed with a profile that grants that entitlement. Otherwise iOS refuses it; this is not a bug.

Uncertainties in the code are marked inline:
- `CPPlaybackConfiguration.Action` case names were not readable from Apple's docs, so the code uses raw value 0. Xcode will show it if this is wrong.
- The code has not been compiled. This environment is Linux, with no iOS SDK. First compile on your Mac.

## Sources

- Apple: [CarPlay](https://developer.apple.com/carplay/), [CarPlay video apps](https://developer.apple.com/documentation/carplay/video),
  [Preparing your iOS app for CarPlay development](https://developer.apple.com/documentation/carplay/preparing-your-ios-app-for-carplay-development),
  [Integrating your video app with CarPlay](https://developer.apple.com/documentation/carplay/integrating-your-video-app-with-carplay),
  [CPPlaybackConfiguration](https://developer.apple.com/documentation/carplay/cpplaybackconfiguration),
  [CPSessionConfiguration](https://developer.apple.com/documentation/carplay/cpsessionconfiguration),
  [CPPlayableItem](https://developer.apple.com/documentation/carplay/cpplayableitem),
  [WWDC26 session 212 "Rev up your CarPlay app"](https://developer.apple.com/videos/play/wwdc2026/212/),
  [carplay-video entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.carplay-video)
- Apple Developer Forums: [843374 blank screen with video entitlement](https://developer.apple.com/forums/thread/843374),
  [831710 video Now Playing configuration (Apple engineer answer)](https://developer.apple.com/forums/thread/831710),
  [847440](https://developer.apple.com/forums/thread/847440) and [848946](https://developer.apple.com/forums/thread/848946) (approval waits)
- Secondary (not read in full, network-blocked here): [autoevolution: APTV broken on iOS 27.2](https://www.autoevolution.com/news/youtube-on-carplay-no-more-popular-app-aptv-no-longer-working-after-ios-272-277655.html),
  [Redmondpie](https://www.redmondpie.com/how-to-play-youtube-netflix-video-in-apple-carplay/),
  [Engadget](https://www.engadget.com/2306196/apple-carplay-how-to-watch-videos/),
  [9to5Mac](https://9to5mac.com/2026/05/06/carplay-video-ios-26/)
- Open source: [dhohnholt/mycar-tv](https://github.com/dhohnholt/mycar-tv) (README only)
