"""Repackage the verified unsigned build without changing executable content."""
import hashlib, plistlib, zipfile, sys
from pathlib import Path

source, target = map(Path,sys.argv[1:])
assert hashlib.sha256(source.read_bytes()).hexdigest() == '46f9fa9125ab4afa07c913f3024e1022f8cb3e468a3c38067652f89cfdac7479'
key = 'Payload/CellUseDemo.app/PlugIns/SkydiveKeyboard.appex/Info.plist'
name = plistlib.loads(Path('Config/Keyboard.plist').read_bytes())['CFBundleDisplayName']
assert name.isascii() and name.isalpha()
with zipfile.ZipFile(source) as old, zipfile.ZipFile(target,'w') as new:
    for entry in old.infolist():
        data = old.read(entry)
        if entry.filename == key:
            info = plistlib.loads(data)
            assert info['CFBundleDisplayName'] == 'Skydive 拼音'
            info['CFBundleDisplayName'] = name
            data = plistlib.dumps(info,fmt=plistlib.FMT_BINARY)
        new.writestr(entry,data)
with zipfile.ZipFile(source) as old, zipfile.ZipFile(target) as new:
    assert new.namelist() == old.namelist()
    assert [n for n in new.namelist() if new.read(n)!=old.read(n)] == [key]
    assert plistlib.loads(new.read(key)) == dict(plistlib.loads(old.read(key)),CFBundleDisplayName=name)
