"""Test only the archive validator. Tiny fixtures are not executable apps."""
import contextlib
import io
import plistlib
import runpy
import struct
import tempfile
import unittest
import zipfile
from pathlib import Path

module = runpy.run_path(str(Path(__file__).with_name("verify-ipa.py")))
root = module["ROOT"]
repo = module["REPO"]


def header(cpu=0x0100000C, platform=2):
    return struct.pack("<14I", 0xfeedfacf, cpu, 0, 2, 1, 24, 0, 0, 0x32, 24, platform, 0, 0, 0)


def fixture():
    contents = {
        root+"BuildCommit.txt": b"a"*40,
        root+"CellUseDemo.debug.dylib": header(),
        root+"Frameworks/WebRTC.framework/Info.plist": plistlib.dumps({"CFBundleExecutable": "WebRTC"}),
        root+"Frameworks/WebRTC.framework/WebRTC": header(),
        root+"zh-Hans.lproj/InfoPlist.strings": (repo/"Examples/CellUseDemo/zh-Hans.lproj/InfoPlist.strings").read_bytes(),
        root+"zh-Hans.lproj/Localizable.strings": plistlib.dumps(
            {"Session model": "模型", "Remaining": "剩余", "Sharing duration": "共享时长",
             "Mute voice": "静音", "Review last action": "操作回看"}, fmt=plistlib.FMT_BINARY
        ),
    }
    for name in ("Assets.car", "SkydiveHero.png", "PlugIns/SkydiveActivity.appex/Assets.car", "LICENSE", "NOTICE", "THIRD_PARTY_NOTICES.md", "DeviceHub-MIT.txt"):
        contents[root+name] = b"test"
    for config, name, suffix in [
        ("Config/Info.plist", "CellUseDemo", ""),
        ("Config/Activity.plist", "SkydiveActivity", ".activity"),
        ("Templates/EmbeddedTunnel/Info.plist", "GlideTunnel", ".tunnel"),
        ("Config/Keyboard.plist", "SkydiveKeyboard", ".keyboard"),
    ]:
        prefix = root + ("PlugIns/"+name+".appex/" if suffix else "")
        settings = plistlib.loads((repo/config).read_bytes())
        settings.update(CFBundleExecutable=name, CFBundleIdentifier="test.app"+suffix, MinimumOSVersion="26.0", UIDeviceFamily=[1, 2])
        contents[prefix+"Info.plist"] = plistlib.dumps(settings)
        contents[prefix+name] = header()
        if suffix == ".keyboard":
            for asset in ("Pinyin.tsv", "Unicode-License.txt"):
                contents[prefix+asset] = (repo/"Examples/PadKeyboard"/asset).read_bytes()
    return contents


class ArchiveChecks(unittest.TestCase):
    def verify(self, contents):
        with tempfile.TemporaryDirectory() as directory, contextlib.redirect_stdout(io.StringIO()):
            path = Path(directory, "fixture.ipa")
            with zipfile.ZipFile(path, "w") as z:
                for name, data in contents.items():
                    entry = zipfile.ZipInfo(name)
                    entry.external_attr = 0o100755 << 16
                    z.writestr(entry, data)
            return module["verify"](path, "a"*40)

    def test_minimal_fixture(self):
        self.assertEqual(len(self.verify(fixture())), 64)

    def test_rejects_wrong_cpu_and_simulator(self):
        for data in (header(0x01000007), header(platform=7)):
            with self.subTest(header=data), self.assertRaises(ValueError):
                self.verify({**fixture(), root+"CellUseDemo.debug.dylib": data})

    def test_framework_container(self):
        items = fixture()
        name = root+"Frameworks/WebRTC.framework/WebRTC"
        def container(cpu):
            return struct.pack(">7I",0xcafebabe,1,cpu,0,32,len(header()),2)+bytes(4)+header()
        self.verify({**items,name:container(0x0100000C)})
        with self.assertRaises(ValueError):
            self.verify({**items,name:container(0x01000007)})

    def test_rejects_signature_or_missing_library(self):
        for command in [struct.pack("<4I",0x1D,16,0,0),
                        struct.pack("<6I",0xC,48,24,0,0,0)+b"@rpath/fake.dylib".ljust(24,b"\0")]:
            blob = bytearray(header()+command)
            struct.pack_into("<II",blob,16,2,24+len(command))
            with self.assertRaises(ValueError):
                self.verify({**fixture(),root+"CellUseDemo":bytes(blob)})

    def test_rejects_wrong_build(self):
        items = fixture()
        key = root+"PlugIns/GlideTunnel.appex/Info.plist"
        items[key] = plistlib.dumps(dict(plistlib.loads(items[key]), CFBundleVersion="0"))
        with self.assertRaises(ValueError):
            self.verify(items)

    def test_rejects_unexpected_inputs(self):
        for key in ("BuildCommit.txt", "PlugIns/SkydiveKeyboard.appex/Pinyin.tsv", "zh-Hans.lproj/Localizable.strings",
                    "embedded.mobileprovision", "../outside"):
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.verify({**fixture(), root+key: b"x"})

    def test_requires_all_extensions(self):
        items = fixture()
        del items[root+"PlugIns/SkydiveActivity.appex/Info.plist"]
        with self.assertRaises(ValueError):
            self.verify(items)


if __name__ == "__main__":
    unittest.main()
