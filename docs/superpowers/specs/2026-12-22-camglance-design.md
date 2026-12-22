# CamGlance design

**Why:** see who is at the door, and recent camera events, on the CarPlay screen, using the Frigate cameras already in Home Assistant.

## What it does
1. **Camera widget:** latest snapshot and last event for a chosen camera. Small widgets appear in CarPlay with no CarPlay entitlement.
2. **Events widget:** the latest events across the chosen cameras.
3. **Drive Mode:** a Live Activity, which iOS shows in CarPlay by itself. When a doorbell or person sensor turns on, it alerts with a fresh snapshot. It can be started by a Shortcuts automation when CarPlay connects.
4. **Live view on the phone:** the Home Assistant HLS stream, falling back to a snapshot every second.

## Not included
- Live video on the CarPlay screen. It needs `com.apple.developer.carplay-video`, which Apple grants to a paid developer team.
- Push alerts. They need a push service; Drive Mode keeps its own connection instead.
- Changes to Home Assistant or Frigate.

## Constraints
- iOS 18.0 or later; built with Xcode 26 on GitHub; unsigned IPA for AppDB to sign.
- **Public repo:** no server address, token, camera name or personal detail in code, tests, logs or the IPA.
- Plain `http` only to private network addresses, because the access token travels with each request.
- The signing profile may not support app groups, so the widget must also work from a pasted setup code, and the Live Activity must carry its own small picture.
- The profile may not sign widget extensions at all, so a phone-only IPA is built as well.

## Approaches considered
- **Widget and Live Activity (chosen):** needs no permission from Apple. View-only, not live video.
- **CarPlay video app:** real live video while parked, but blocked until Apple approves an entitlement. Can be added later.
- **Unofficial apps on the car's own screen:** live video without Apple, but untested on this car and a warranty risk.

## How Drive Mode stays connected
iOS suspends background apps. Drive Mode uses background location, at low accuracy, to keep running and hold a Home Assistant connection. Location is never stored or sent. It stops after 8 hours, which is also the Live Activity limit.
