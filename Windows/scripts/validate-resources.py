"""Validate WinUI resource coverage and format parameters across supported languages."""
import hashlib
from pathlib import Path
import re
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1] / "src" / "TubiDesk.Windows"
LOCALES = ("en-GB", "en-US", "en-CA", "fr", "es")
FORMAT = re.compile(r"\{\d+(?:[^}]*)\}")


def resources(locale):
    path = ROOT / "Strings" / locale / "Resources.resw"
    items = {}
    for item in ET.parse(path).findall("data"):
        key, value = item.attrib["name"], item.findtext("value")
        if key in items or not value:
            raise ValueError(f"{path}: duplicate or empty entry {key}")
        items[key] = value
    return items


base = resources(LOCALES[0])
for locale in LOCALES[1:]:
    translation = resources(locale)
    if translation.keys() != base.keys():
        raise ValueError(f"{locale}: resource key set differs")
    for key, value in base.items():
        if sorted(FORMAT.findall(value)) != sorted(FORMAT.findall(translation[key])):
            raise ValueError(f"{locale}: format fields differ for {value!r}")

pattern = re.compile(r'\b(?:this\.T|T|F|Button|AppButton|Input|Heading|Choose|Genre)\("([^"\n]+)"')
for path in ROOT.glob("*.cs"):
    for label in set(pattern.findall(path.read_text(encoding="utf-8"))):
        key = "s_" + hashlib.sha256(label.encode("utf-8")).hexdigest()[:16]
        if key not in base:
            raise ValueError(f"{path.name}: missing resource {label!r}")

print(f"Validated {len(base)} resources across {len(LOCALES)} locales.")
