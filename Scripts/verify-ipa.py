"""Check the actual archive independently of the Xcode build directory."""
import hashlib
import plistlib
import struct
import sys
import zipfile
from pathlib import Path

path = Path(sys.argv[1])
expected = plistlib.loads((Path(__file__).resolve().parents[1] / "Config/Info.plist").read_bytes())
with zipfile.ZipFile(path) as ipa:
    if ipa.testzip() is not None:
        raise ValueError("IPA CRC failure")
    root = "Payload/CellUseDemo.app/"
    names = set(ipa.namelist())
    for resource in ["Assets.car", "zh-Hans.lproj/InfoPlist.strings", "zh-Hans.lproj/Localizable.strings"]:
        if not ipa.read(root + resource):
            raise ValueError(resource)
    extensions = [p for p in names if p.startswith(root+"PlugIns/") and p.endswith(".appex/Info.plist")]
    if len(extensions) != 2:
        raise ValueError(extensions)
    points = set()
    for filename in [root+"Info.plist", *sorted(extensions)]:
        info = plistlib.loads(ipa.read(filename))
        if filename != root+"Info.plist":
            points.add(info["NSExtension"]["NSExtensionPointIdentifier"])
        for key in ("CFBundleShortVersionString", "CFBundleVersion"):
            if info[key] != expected[key]:
                raise ValueError((filename, key, info[key]))
        executable = filename[:-len("Info.plist")] + info["CFBundleExecutable"]
        with ipa.open(executable) as binary:
            if struct.unpack("<II", binary.read(8)) != (0xfeedfacf, 0x0100000c):
                raise ValueError("Expected thin ARM64 Mach-O: "+executable)
        print(executable, info["CFBundleVersion"], "arm64")
    if points != {"com.apple.widgetkit-extension", "com.apple.networkextension.packet-tunnel"}:
        raise ValueError(points)
print("IPA SHA256", hashlib.sha256(path.read_bytes()).hexdigest())
