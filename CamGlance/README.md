# CamGlance

Shows Home Assistant cameras, Frigate events and doorbell alerts on the CarPlay screen, without a CarPlay entitlement.

| In the car | How |
|---|---|
| Latest picture and event from a camera | **Camera** widget |
| Latest events from all cameras | **Camera Events** widget |
| An alert with a picture when someone rings | **Drive Mode**, a Live Activity |

It doesn't show live video on the CarPlay screen. That needs `com.apple.developer.carplay-video`, which Apple grants to paid developer teams. Live video works on the phone.

## Install

1. Download **CamGlance.ipa** from the [latest build](../../../releases/tag/camglance-latest).
2. Upload it to AppDB (or another signing service) and install it.
3. If signing or installing fails, your signing profile probably can't sign widgets. **CamGlance-phone-only.ipa** will install, but it can't put anything in CarPlay.

A signing profile with a single fixed app ID can only hold one app at a time. Installing CamGlance with it **replaces** whatever app you installed with it before.

## Set up

1. In Home Assistant, tap your name, then **Security**, **Long-lived access tokens**, **Create token**. A separate, non-admin Home Assistant user is safest.
2. Open CamGlance. Enter the address that works away from home, paste the token, and tap **Connect**.
3. Choose your cameras and tap **Save**.

## Put it in CarPlay

**Widgets:** on the iPhone, open Settings › General › CarPlay › your car › Widgets, and add **Camera** or **Camera Events**. In the car, swipe right from the Dashboard to see them.

If a widget says "Open CamGlance to set up", signing removed the storage the app and widget share. In CamGlance, tap Settings › **Copy setup code**, then edit the widget and paste it.

**Drive Mode:** on the **Drive** tab, tap **Start Drive Mode**, then **Send a test alert in 10 seconds** and watch the car screen. The first time, the lock screen asks **Allow Live Activities from CamGlance?** Tap **Allow**. The same tab explains how to start it automatically when CarPlay connects.

## Good to know

- iOS decides how often widgets refresh. Expect about every 15 minutes or slower, and straight away after a Drive Mode alert.
- Drive Mode uses location only so that iOS lets it keep running. Positions are never stored or sent.
- The access token stays on the iPhone. If your signing profile shares storage between apps, other apps signed with it could read the token.

## Develop

`Core` is plain Swift: `swift test`. `CI/mock_ha.py` is a stand-in Home Assistant for the simulator tests. `CI/build_ipa.sh` builds the IPAs on a Mac with XcodeGen.
