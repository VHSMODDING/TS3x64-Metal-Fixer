"""Check the launch-time translation catalog against the Swift fallback strings."""
import json
import plistlib
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
source = (root / "app/main.swift").read_text()
keys = {json.loads(s) for s in re.findall(r'\btr\(("(?:[^"\\]|\\.)*")', source)}
catalog = json.loads((root / "assets/Localizations.json").read_text())
for name in ("Info.plist", "Info-Xcode.plist"):
    languages = plistlib.loads((root / "app" / name).read_bytes())["CFBundleLocalizations"]
    assert set(languages) == set(catalog) | {"en"}, name

def markers(text):
    return (text.count("%@"), text.count("**"), text.count("\n"),
            re.findall(r'https://[^)]+', text))

for language, translations in catalog.items():
    assert keys == translations.keys(), (language, keys ^ translations.keys())
    for key, value in translations.items():
        assert value.strip() and markers(key) == markers(value), (language, key, value)
print(f"{len(keys)} messages, {len(catalog) + 1} languages including English")
