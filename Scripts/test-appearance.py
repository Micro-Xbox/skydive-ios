"""Static regression checks for setup surfaces and SideStore registration."""
import plistlib
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = root / "Examples/CellUseDemo"
setup = (app / "PhoneSetup.swift").read_text()
home = (app / "GlideHome.swift").read_text()
strings = (app / "zh-Hans.lproj/Localizable.strings").read_text()
for view in (setup, home):
    assert ".background { SkydiveBackdrop() }" in view
    assert ".background(.white" not in view
assert "Color(uiColor:.secondarySystemGroupedBackground)" in setup
assert "Color(uiColor:.systemGroupedBackground)" in setup
for title, body in re.findall(r'item\("[^"]+","([^"]+)","([^"]+)"\)',setup):
    for key in (title, body):
        assert f'"{key}" = "' in strings, key
for key in ["Close","Done","Phone setup","You’re all set","Session controls", "Hide controls"]:
    assert f'"{key}" = "' in strings, key
for folder in ("Config/Keyboard.plist","Config/Activity.plist","Config/Info.plist","Templates/EmbeddedTunnel/Info.plist"):
    bundle = plistlib.loads((root/folder).read_bytes())
    assert bundle.get("CFBundleDisplayName","").isascii(), folder
    assert bundle["CFBundleVersion"] == plistlib.loads((root/"Config/Info.plist").read_bytes())["CFBundleVersion"]
print("PASS: adaptive setup surfaces, instruction strings, ASCII display names, matching versions")

session = (app / "PadSession.swift").read_text()
assert "AudioBloom" not in session and "SkydiveBloom" not in session
assert "else if expanded" not in session
for action in ('Text("Start session")', 'Button("Start with text")', 'Button("Settings"', 'Button("Replies"', 'live.stop()', 'live.toggleVoice()', 'togglePause'):
    assert action in session, action
print("PASS: no top logo in PadSession, voice, text, settings, replies and controls retained")
