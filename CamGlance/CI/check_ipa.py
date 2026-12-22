"""Checks a built IPA: structure, identifiers, and that nothing private is inside."""
import plistlib, re, struct, sys, zipfile

path, widgets = sys.argv[1], sys.argv[2] == "widgets"
z = zipfile.ZipFile(path)
assert z.testzip() is None
root = "Payload/CamGlance.app/"
app = plistlib.loads(z.read(root + "Info.plist"))
assert app["CFBundleIdentifier"] == "com.camglance.app" and app["NSSupportsLiveActivities"] is True
assert "location" in app["UIBackgroundModes"] and app["MinimumOSVersion"] == "18.0", app["MinimumOSVersion"]
assert "CFBundleIcons" in app, "no icon"
binaries = [root + app["CFBundleExecutable"]]
plugins = [n for n in z.namelist() if n.startswith(root + "PlugIns/") and n.endswith(".appex/Info.plist")]
assert len(plugins) == (1 if widgets else 0), plugins
for p in plugins:
    info = plistlib.loads(z.read(p))
    assert info["CFBundleIdentifier"].startswith(app["CFBundleIdentifier"] + ".")
    assert info["CFBundleVersion"] == app["CFBundleVersion"]
    assert info["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension"
    binaries.append(p.replace("Info.plist", info["CFBundleExecutable"]))
for b in binaries:
    magic, cpu = struct.unpack("<II", z.read(b)[:8])
    assert magic == 0xFEEDFACF and cpu == 0x0100000C, f"{b} is not arm64"
hosts = {h for n in z.namelist() for h in re.findall(rb"https?://([a-z0-9.-]+)", z.read(n))}
allowed = (b"apple.com", b"example.com", b"w3.org")
odd = [h for h in hosts if not h.endswith(allowed)]
assert not odd, f"unexpected addresses inside: {odd}"
assert not any("mobileprovision" in n for n in z.namelist())
print("OK", path, app["CFBundleShortVersionString"], app["CFBundleVersion"], "widgets" if widgets else "phone only", len(z.namelist()), "files")
