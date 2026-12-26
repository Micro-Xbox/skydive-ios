#!/usr/bin/env python3
"""Validate the archive, independent of DerivedData, before distributing it."""
import argparse
import hashlib
import plistlib
import re
import struct
import zipfile
from pathlib import Path, PurePosixPath

REPO = Path(__file__).resolve().parents[1]
ROOT = "Payload/CellUseDemo.app/"
POINTS = {
    "com.apple.widgetkit-extension": ".activity",
    "com.apple.networkextension.packet-tunnel": ".tunnel",
    "com.apple.keyboard-service": ".keyboard",
}


def check_device(name, data, names):
    """Allow ARM64 and single-slice ARM64 framework containers only."""
    if data.startswith(bytes.fromhex("cafebabe")):
        count, cpu, _, start, length, _ = struct.unpack_from(">6I", data, 4)
        if count != 1 or cpu != 0x0100000C or start < 28 or start + length > len(data):
            raise ValueError("Invalid ARM64 container in " + name)
        data = data[start:start+length]
    magic, cpu, _, _, count, size = struct.unpack_from("<6I", data)
    if (magic, cpu) != (0xfeedfacf, 0x0100000c) or len(data) < 32 + size:
        raise ValueError(f"Expected a thin ARM64 Mach-O in {name}")
    device = False
    offset = 32
    for _ in range(count):
        cmd, length = struct.unpack_from("<II", data, offset)
        if length < 8 or offset + length > 32 + size:
            raise ValueError("Malformed load command in " + name)
        if cmd == 0x1D:
            raise ValueError("Unexpected code signature in " + name)
        if cmd in (0xC, 0x80000018, 0x8000001F, 0x80000023):
            start = struct.unpack_from("<I", data, offset+8)[0]
            if not 24 <= start < length:
                raise ValueError("Bad library command in " + name)
            lib = data[offset+start:offset+length].split(b"\0",1)[0].decode()
            if lib.startswith("@rpath/") and not lib.startswith("@rpath/libswift"):
                tail = lib[7:]
                if ROOT+"Frameworks/"+tail not in names and str(PurePosixPath(name).parent / tail) not in names:
                    raise ValueError(f"{name} missing {lib}")
                print("  links", lib)
        if cmd == 0x32:  # LC_BUILD_VERSION, platform = iOS
            if length < 24 or struct.unpack_from("<I", data, offset + 8)[0] != 2:
                raise ValueError("Non-device platform in " + name)
            device = True
        if cmd == 0x25:  # LC_VERSION_MIN_IPHONEOS
            device = True
        offset += length
    if not device or offset != 32 + size:
        raise ValueError("Cannot verify iPhoneOS platform for " + name)
    print("arm64 iphoneos unsigned", name)


def resource_has(data, key):
    if data.startswith((b"bplist", b"<?xml")):
        return bool(plistlib.loads(data).get(key))
    return any(key.encode(encoding) in data for encoding in ("utf-8", "utf-16-le", "utf-16-be"))


def verify(path, commit=None):
    expected = plistlib.loads((REPO / "Config/Info.plist").read_bytes())
    with zipfile.ZipFile(path) as ipa:
        if ipa.testzip() is not None:
            raise ValueError("IPA CRC failure")
        names = set(ipa.namelist())
        if len(names) != len(ipa.namelist()) or any(
            not n.startswith(ROOT) or ".." in n.split("/") or n.endswith(".mobileprovision") or "_CodeSignature/" in n
            for n in names
        ):
            raise ValueError("Duplicate, unexpected or provisioned archive member")
        if commit:
            if not re.fullmatch("[0-9a-f]{40}", commit) or ipa.read(ROOT + "BuildCommit.txt").decode().strip() != commit:
                raise ValueError("Source commit mismatch")
            print("Source", commit)
        info = plistlib.loads(ipa.read(ROOT + "Info.plist"))
        print("App", info["CFBundleIdentifier"], info["CFBundleShortVersionString"],
              "Build", info["CFBundleVersion"], "Minimum OS", info["MinimumOSVersion"])
        if not info.get("NSSupportsLiveActivities") or "audio" not in info["UIBackgroundModes"]:
            raise ValueError("Missing Live Activity or background audio configuration")
        if 2 not in info.get("UIDeviceFamily", []) or len(info.get("UISupportedInterfaceOrientations~ipad", [])) != 4:
            raise ValueError("Missing iPad or orientation support")
        for name in ("Assets.car", "SkydiveHero.png", "PlugIns/SkydiveActivity.appex/Assets.car", "LICENSE", "NOTICE", "THIRD_PARTY_NOTICES.md", "DeviceHub-MIT.txt"):
            if not ipa.read(ROOT + name):
                raise ValueError("Empty " + name)
        reasons = ipa.read(ROOT + "zh-Hans.lproj/InfoPlist.strings")
        for key in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSLocalNetworkUsageDescription"):
            if not info.get(key) or not resource_has(reasons, key):
                raise ValueError("Missing permission message " + key)
        strings = ipa.read(ROOT + "zh-Hans.lproj/Localizable.strings")
        for key in ("Session model", "Remaining", "Sharing duration", "Mute voice", "Review last action"):
            if not resource_has(strings, key):
                raise ValueError("Missing localized string " + key)
        print("Verified iPad orientations, Live Activities, audio, Chinese resources and permission messages")
        extensions = sorted(n for n in names if n.startswith(ROOT+"PlugIns/") and n.endswith(".appex/Info.plist"))
        if len(extensions) != len(POINTS):
            raise ValueError(extensions)
        seen = set()
        binaries = set()
        for filename in [ROOT + "Info.plist", *extensions]:
            bundle = plistlib.loads(ipa.read(filename))
            prefix = filename[:-len("Info.plist")]
            binaries.add(prefix + bundle["CFBundleExecutable"])
            for key in ("CFBundleShortVersionString", "CFBundleVersion"):
                if bundle[key] != expected[key]:
                    raise ValueError((filename, key, bundle[key]))
            if bundle["MinimumOSVersion"] != info["MinimumOSVersion"] or 2 not in bundle["UIDeviceFamily"]:
                raise ValueError("Mismatched deployment or missing iPad support " + filename)
            if filename == ROOT + "Info.plist":
                continue
            extension = bundle["NSExtension"]
            point = extension["NSExtensionPointIdentifier"]
            if point not in POINTS or point in seen or bundle["CFBundleIdentifier"] != info["CFBundleIdentifier"] + POINTS[point]:
                raise ValueError("Unexpected extension " + filename)
            seen.add(point)
            print("Extension", point, bundle["CFBundleIdentifier"], bundle["CFBundleVersion"])
            if point == "com.apple.keyboard-service":
                if not extension["NSExtensionAttributes"]["RequestsOpenAccess"] or not extension["NSExtensionPrincipalClass"].endswith(".KeyboardViewController"):
                    raise ValueError("Unexpected keyboard configuration")
                for name in ("Pinyin.tsv", "Unicode-License.txt"):
                    data = ipa.read(prefix + name)
                    if not data or data != (REPO / "Examples/PadKeyboard" / name).read_bytes():
                        raise ValueError("Keyboard resource mismatch " + name)
                    print("Keyboard resource", name, hashlib.sha256(data).hexdigest())
        for filename in names:
            if filename.endswith(".framework/Info.plist"):
                framework = plistlib.loads(ipa.read(filename))
                binaries.add(filename[:-len("Info.plist")] + framework["CFBundleExecutable"])
            if filename.endswith(".dylib"):
                binaries.add(filename)
        has_webrtc = False
        for filename in sorted(binaries):
            data = ipa.read(filename)
            if not (ipa.getinfo(filename).external_attr >> 16 & 0o111):
                raise ValueError("Non-executable " + filename)
            check_device(filename, data, names)
            has_webrtc |= "/WebRTC.framework/WebRTC" in filename or b"RTCPeerConnectionFactory" in data
        if not has_webrtc:
            raise ValueError("Missing WebRTC code")
        print("CRC verified", len(names), "entries", path.stat().st_size, "bytes")
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    print("IPA SHA256", digest)
    return digest


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("ipa", type=Path)
    parser.add_argument("--commit")
    parser.add_argument("--checksum", action="store_true")
    args = parser.parse_args()
    digest = verify(args.ipa, args.commit)
    if args.checksum:
        args.ipa.with_suffix(".ipa.sha256").write_text(f"{digest}  {args.ipa.name}\n")
