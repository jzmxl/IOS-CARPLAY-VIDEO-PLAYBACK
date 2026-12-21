#!/usr/bin/env python3
"""Read-only inspector for .ipa / .app bundles and .mobileprovision files.

Runs on macOS or Linux with the Python 3 standard library only.
Nothing is executed from the inspected bundle; files are parsed as data.

Usage:
  python3 -I tools/inspect_ipa.py ipa  <file.ipa | Something.app>  [--json out.json]
  python3 -I tools/inspect_ipa.py profile <file.mobileprovision>   [--json out.json]
"""
import argparse
import json
import plistlib
import re
import struct
import sys
import tempfile
import zipfile
from datetime import datetime, timezone
from pathlib import Path

# ---------------------------------------------------------------- Mach-O ----

FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
MH_MAGIC_64 = 0xFEEDFACF
MH_MAGIC = 0xFEEDFACE

LC_REQ_DYLD = 0x80000000
LC_LOAD_DYLIB = 0xC
LC_ID_DYLIB = 0xD
LC_LOAD_WEAK_DYLIB = 0x18 | LC_REQ_DYLD
LC_REEXPORT_DYLIB = 0x1F | LC_REQ_DYLD
LC_RPATH = 0x1C | LC_REQ_DYLD
LC_CODE_SIGNATURE = 0x1D
LC_ENCRYPTION_INFO = 0x21
LC_ENCRYPTION_INFO_64 = 0x2C
LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25

CPU_NAMES = {0x0100000C: "arm64", 0x0000000C: "arm", 0x01000007: "x86_64", 0x0200000C: "arm64_32"}

CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_EMBEDDED_ENTITLEMENTS = 0xFADE7171
CSMAGIC_EMBEDDED_DER_ENTITLEMENTS = 0xFADE7172
CSMAGIC_CODEDIRECTORY = 0xFADE0C02


def _ver(v):
    return f"{v >> 16}.{(v >> 8) & 0xFF}.{v & 0xFF}"


def _cstr(buf, off):
    end = buf.find(b"\0", off)
    return buf[off:end if end != -1 else len(buf)].decode("utf-8", "replace")


def parse_thin(data, base=0):
    magic = struct.unpack_from("<I", data, base)[0]
    if magic not in (MH_MAGIC_64, MH_MAGIC):
        return {"error": f"not a thin Mach-O (magic {magic:#x})"}
    is64 = magic == MH_MAGIC_64
    cputype, _sub, filetype, ncmds, _size, _flags = struct.unpack_from("<iiIIII", data, base + 4)
    off = base + (32 if is64 else 28)
    out = {
        "cpu": CPU_NAMES.get(cputype & 0xFFFFFFFF, hex(cputype & 0xFFFFFFFF)),
        "filetype": filetype,
        "dylibs": [], "weak_dylibs": [], "rpaths": [],
        "encryption": None, "min_os": None, "sdk": None,
        "entitlements_xml": None, "entitlements_der_present": False,
        "signing_identifier": None, "team_id": None,
    }
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB):
            name_off = struct.unpack_from("<I", data, off + 8)[0]
            name = _cstr(data, off + name_off)
            (out["weak_dylibs"] if cmd == LC_LOAD_WEAK_DYLIB else out["dylibs"]).append(name)
        elif cmd == LC_RPATH:
            p_off = struct.unpack_from("<I", data, off + 8)[0]
            out["rpaths"].append(_cstr(data, off + p_off))
        elif cmd in (LC_ENCRYPTION_INFO, LC_ENCRYPTION_INFO_64):
            cryptoff, cryptsize, cryptid = struct.unpack_from("<III", data, off + 8)
            out["encryption"] = {"cryptid": cryptid, "cryptoff": cryptoff, "cryptsize": cryptsize,
                                 "encrypted": cryptid != 0}
        elif cmd == LC_BUILD_VERSION:
            platform, minos, sdk = struct.unpack_from("<III", data, off + 8)
            out["platform"] = platform
            out["min_os"], out["sdk"] = _ver(minos), _ver(sdk)
        elif cmd == LC_VERSION_MIN_IPHONEOS:
            minos, sdk = struct.unpack_from("<II", data, off + 8)
            out["min_os"], out["sdk"] = _ver(minos), _ver(sdk)
        elif cmd == LC_CODE_SIGNATURE:
            dataoff, datasize = struct.unpack_from("<II", data, off + 8)
            _parse_signature(data[base + dataoff: base + dataoff + datasize], out)
        off += cmdsize
    return out


def _parse_signature(blob, out):
    if len(blob) < 12:
        return
    magic, _length, count = struct.unpack_from(">III", blob, 0)
    if magic != CSMAGIC_EMBEDDED_SIGNATURE:
        return
    for i in range(count):
        _type, boff = struct.unpack_from(">II", blob, 12 + i * 8)
        bmagic, blen = struct.unpack_from(">II", blob, boff)
        payload = blob[boff + 8: boff + blen]
        if bmagic == CSMAGIC_EMBEDDED_ENTITLEMENTS:
            out["entitlements_xml"] = payload.decode("utf-8", "replace")
        elif bmagic == CSMAGIC_EMBEDDED_DER_ENTITLEMENTS:
            out["entitlements_der_present"] = True
        elif bmagic == CSMAGIC_CODEDIRECTORY and out["signing_identifier"] is None:
            # CodeDirectory: version@8, identOffset@20, teamOffset@48 (version >= 0x20200)
            version = struct.unpack_from(">I", blob, boff + 8)[0]
            ident_off = struct.unpack_from(">I", blob, boff + 20)[0]
            out["signing_identifier"] = _cstr(blob, boff + ident_off)
            if version >= 0x20200:
                team_off = struct.unpack_from(">I", blob, boff + 48)[0]
                if team_off:
                    out["team_id"] = _cstr(blob, boff + team_off)


def parse_macho(path):
    data = Path(path).read_bytes()
    magic_be = struct.unpack_from(">I", data, 0)[0]
    slices = []
    if magic_be in (FAT_MAGIC, FAT_MAGIC_64):
        nfat = struct.unpack_from(">I", data, 4)[0]
        for i in range(nfat):
            if magic_be == FAT_MAGIC:
                _cpu, _sub, offset, _size, _align = struct.unpack_from(">iiIII", data, 8 + i * 20)
            else:
                _cpu, _sub, offset, _size, _align, _r = struct.unpack_from(">iiQQII", data, 8 + i * 32)
            slices.append(parse_thin(data, offset))
    else:
        slices.append(parse_thin(data, 0))
    return slices, data


# ---------------------------------------------------------------- strings ---

# Symbols / selectors / plist keys that reveal how video reaches a car display.
INTERESTING = [
    # CarPlay framework
    "CPTemplateApplicationScene", "CPTemplateApplicationSceneDelegate", "CPInterfaceController",
    "CPSessionConfiguration", "supportsVideoPlayback", "CPPlaybackConfiguration", "preferredPresentation",
    "CPNowPlayingTemplate", "CPListTemplate", "CPGridTemplate", "CPTabBarTemplate", "CPWindow",
    "CPTemplateApplicationDashboardScene", "CPTemplateApplicationInstrumentClusterScene",
    "carWindow", "CPMapTemplate", "CPPlaybackPresentation",
    # Scenes / screens
    "UIWindowSceneSessionRoleExternalDisplay", "UIWindowSceneSessionRoleExternalDisplayNonInteractive",
    "CPTemplateApplicationSceneSessionRoleApplication", "UIScreenDidConnectNotification",
    "UIScreen", "screens", "mirroredScreen", "overscanCompensation",
    # AVFoundation / AirPlay
    "AVPlayer", "AVPlayerLayer", "AVPlayerViewController", "allowsExternalPlayback",
    "usesExternalPlaybackWhileExternalScreenIsActive", "externalPlaybackActive", "isExternalPlaybackActive",
    "AVRoutePickerView", "AVRouteDetector", "multipleRoutesDetected", "prioritizesVideoDevices",
    "AVSampleBufferDisplayLayer", "AVSampleBufferRenderSynchronizer", "AVPictureInPictureController",
    "AVAudioSessionPortCarAudio", "AVAudioSessionRouteChangeNotification",
    # Video engines
    "VLCMediaPlayer", "VLCMedia", "MobileVLCKit", "VLCKit", "libvlc", "drawable", "KSPlayer", "FFmpeg",
    "libavcodec", "mpv",
    # Screen capture / mirroring
    "RPScreenRecorder", "RPBroadcast", "ReplayKit", "RPSystemBroadcastPickerView",
    # Private-API smells
    "CARSession", "CRCarPlay", "CarPlayServices", "SBSExternalDisplay", "_UIScreen", "FBSDisplay",
    "AirPlayReceiver", "MediaRemote", "MRMediaRemote", "dlopen", "dlsym", "NSClassFromString",
    "PrivateFrameworks",
    # Trial / purchase (identified only to note them; not analysed further)
    "StoreKit", "SKPaymentQueue", "Product.purchase", "RevenueCat",
    # Media servers
    "Jellyfin", "Emby", "Plex", "/Users/AuthenticateByName", "X-Emby-Authorization", "M3U", "#EXTINF",
    "smb://", "webdav", "UPnP", "SSDP", "urn:schemas-upnp-org",
]


def scan_strings(data, words):
    hits = {}
    for w in words:
        c = data.count(w.encode())
        if c:
            hits[w] = c
    return hits


def ascii_strings(data, needle_regex, limit=60, minlen=6):
    rx = re.compile(rb"[\x20-\x7e]{%d,}" % minlen)
    pat = re.compile(needle_regex)
    found = []
    for m in rx.finditer(data):
        s = m.group().decode()
        if pat.search(s) and s not in found:
            found.append(s)
            if len(found) >= limit:
                break
    return found


# ---------------------------------------------------------------- bundle ----

def load_plist(path):
    try:
        with open(path, "rb") as f:
            return plistlib.load(f)
    except Exception as e:  # noqa: BLE001
        return {"_error": str(e)}


def parse_profile_bytes(raw):
    start = raw.find(b"<?xml")
    end = raw.find(b"</plist>")
    if start == -1 or end == -1:
        raise ValueError("no embedded plist found")
    return plistlib.loads(raw[start:end + len(b"</plist>")])


def summarize_profile(p):
    now = datetime.now(timezone.utc)
    exp = p.get("ExpirationDate")
    if exp is not None and exp.tzinfo is None:
        exp = exp.replace(tzinfo=timezone.utc)
    ents = p.get("Entitlements", {})
    devices = p.get("ProvisionedDevices")
    kind = ("enterprise/in-house" if p.get("ProvisionsAllDevices")
            else "development" if ents.get("get-task-allow") else "ad-hoc/distribution")
    return {
        "Name": p.get("Name"),
        "AppIDName": p.get("AppIDName"),
        "TeamName": p.get("TeamName"),
        "TeamIdentifier": p.get("TeamIdentifier"),
        "Platform": p.get("Platform"),
        "CreationDate": str(p.get("CreationDate")),
        "ExpirationDate": str(exp),
        "Expired": bool(exp and exp < now),
        "ProfileKind(inferred)": kind,
        "ProvisionedDeviceCount": len(devices) if devices else 0,
        "IsXcodeManaged": p.get("IsXcodeManaged"),
        "Entitlements": ents,
        "CarPlay": {k: ents.get(k, "ABSENT") for k in (
            "com.apple.developer.carplay-video", "com.apple.developer.carplay-audio",
            "com.apple.developer.carplay-communication", "com.apple.developer.carplay-maps",
            "com.apple.developer.carplay-charging", "com.apple.developer.carplay-parking",
            "com.apple.developer.carplay-quick-ordering", "com.apple.developer.carplay-fueling",
            "com.apple.developer.carplay-driving-task", "com.apple.developer.playable-content")},
        "DeveloperCertificateCount": len(p.get("DeveloperCertificates", [])),
    }


def inspect_bundle(app):
    info = load_plist(app / "Info.plist")
    exe_name = info.get("CFBundleExecutable", app.stem)
    report = {"bundle": app.name, "info_plist": {}, "scenes": None, "binaries": {}, "frameworks": [],
              "plugins": [], "embedded_profile": None, "strings": {}}
    keys = ["CFBundleIdentifier", "CFBundleDisplayName", "CFBundleName", "CFBundleShortVersionString",
            "CFBundleVersion", "MinimumOSVersion", "DTPlatformVersion", "DTSDKName", "DTXcode",
            "UIRequiredDeviceCapabilities", "UIBackgroundModes", "UIDeviceFamily",
            "NSLocalNetworkUsageDescription", "NSBonjourServices", "NSAppTransportSecurity",
            "UISupportsDocumentBrowser", "LSSupportsOpeningDocumentsInPlace", "UIFileSharingEnabled",
            "CFBundleDocumentTypes", "UTImportedTypeDeclarations", "CFBundleURLTypes",
            "UIApplicationSupportsMultipleScenes", "UIApplicationSupportsIndirectInputEvents",
            "AVInitialRouteSharingPolicy", "GCSupportsControllerUserInteraction"]
    for k in keys:
        if k in info:
            report["info_plist"][k] = info[k]
    report["info_plist_other_keys"] = sorted(k for k in info if k not in keys and not k.startswith("CFBundleIcon"))
    report["scenes"] = info.get("UIApplicationSceneManifest")

    prof = app / "embedded.mobileprovision"
    if prof.exists():
        try:
            report["embedded_profile"] = summarize_profile(parse_profile_bytes(prof.read_bytes()))
        except Exception as e:  # noqa: BLE001
            report["embedded_profile"] = {"_error": str(e)}

    main = app / exe_name
    all_data = b""
    if main.exists():
        slices, data = parse_macho(main)
        all_data += data
        report["binaries"][exe_name] = slices
        report["main_binary_size"] = len(data)
    fw_dir = app / "Frameworks"
    if fw_dir.exists():
        for fw in sorted(fw_dir.iterdir()):
            entry = {"name": fw.name}
            if fw.suffix == ".framework":
                finfo = load_plist(fw / "Info.plist") if (fw / "Info.plist").exists() else {}
                entry["id"] = finfo.get("CFBundleIdentifier")
                entry["version"] = finfo.get("CFBundleShortVersionString")
                fexe = fw / finfo.get("CFBundleExecutable", fw.stem)
                if fexe.exists():
                    s, d = parse_macho(fexe)
                    entry["encrypted"] = any((x.get("encryption") or {}).get("encrypted") for x in s)
                    entry["size"] = len(d)
                    all_data += d
            report["frameworks"].append(entry)
    pl_dir = app / "PlugIns"
    if pl_dir.exists():
        for ext in sorted(pl_dir.iterdir()):
            einfo = load_plist(ext / "Info.plist") if (ext / "Info.plist").exists() else {}
            pe = {"name": ext.name, "id": einfo.get("CFBundleIdentifier"),
                  "NSExtension": einfo.get("NSExtension", {}).get("NSExtensionPointIdentifier")}
            eexe = ext / einfo.get("CFBundleExecutable", ext.stem)
            if eexe.exists():
                s, d = parse_macho(eexe)
                pe["entitlements_xml"] = s[0].get("entitlements_xml") if s else None
                all_data += d
            report["plugins"].append(pe)

    report["strings"]["keyword_hits"] = scan_strings(all_data, INTERESTING)
    report["strings"]["scene_and_carplay_classes"] = ascii_strings(
        all_data, r"(SceneDelegate|CarPlay|ExternalDisplay|CPTemplate|CPSession|CPPlayback|Presentation"
                  r"|supportsVideo|AirPlay|externalPlayback|ExternalPlayback)", limit=120)
    return report


def open_bundle(path):
    path = Path(path)
    if path.is_dir() and path.suffix == ".app":
        return path, None
    tmp = tempfile.TemporaryDirectory(prefix="ipa_inspect_")
    with zipfile.ZipFile(path) as z:
        for n in z.namelist():
            if ".." in Path(n).parts or n.startswith("/"):
                raise ValueError(f"unsafe path in archive: {n}")
        z.extractall(tmp.name)
    apps = list(Path(tmp.name, "Payload").glob("*.app"))
    if not apps:
        raise ValueError("no Payload/*.app in archive")
    return apps[0], tmp


def print_report(r):
    def h(t):
        print(f"\n=== {t} ===")
    if "bundle" not in r:
        h("Provisioning profile")
        for k, v in r.items():
            if k != "Entitlements":
                print(f"{k}: {v}")
        h("Entitlements granted by profile")
        print(json.dumps(r.get("Entitlements", {}), indent=2, default=str))
        return
    h("Info.plist")
    print(json.dumps(r["info_plist"], indent=2, default=str))
    h("Scene manifest")
    print(json.dumps(r["scenes"], indent=2, default=str))
    for name, slices in r["binaries"].items():
        for s in slices:
            h(f"Mach-O {name} [{s.get('cpu')}]")
            print(f"min iOS {s.get('min_os')}, SDK {s.get('sdk')}, encryption {s.get('encryption')}")
            print(f"signing identifier {s.get('signing_identifier')}, team {s.get('team_id')}")
            print("linked:", *s["dylibs"], sep="\n  ")
            if s["weak_dylibs"]:
                print("weak:", *s["weak_dylibs"], sep="\n  ")
            h("Code-signature entitlements (main binary)")
            print(s.get("entitlements_xml") or "(none embedded)")
    h("Embedded frameworks")
    for f in r["frameworks"]:
        print(f"  {f}")
    h("App extensions")
    for p in r["plugins"]:
        print(f"  {p['name']} {p['id']} {p['NSExtension']}")
    if r["embedded_profile"]:
        h("Embedded provisioning profile")
        print(json.dumps({k: v for k, v in r["embedded_profile"].items() if k != "Entitlements"},
                         indent=2, default=str))
    h("Keyword hits (all binaries)")
    for k, v in sorted(r["strings"]["keyword_hits"].items()):
        print(f"  {k}: {v}")
    h("Scene / CarPlay / AirPlay related strings")
    for s in r["strings"]["scene_and_carplay_classes"]:
        print(f"  {s}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("kind", choices=["ipa", "profile"])
    ap.add_argument("path")
    ap.add_argument("--json")
    a = ap.parse_args()
    if a.kind == "profile":
        report = summarize_profile(parse_profile_bytes(Path(a.path).read_bytes()))
    else:
        app, tmp = open_bundle(a.path)
        try:
            report = inspect_bundle(app)
        finally:
            if tmp:
                tmp.cleanup()
    print_report(report)
    if a.json:
        Path(a.json).write_text(json.dumps(report, indent=2, default=str))
    return 0


if __name__ == "__main__":
    sys.exit(main())
