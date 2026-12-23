#!/usr/bin/env python3
"""Local sanity check for the standalone QMS iOS source tree."""
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
errors = []


def check(cond: bool, msg: str) -> None:
    if not cond:
        errors.append(msg)


pbx = ROOT / "QMSBoard.xcodeproj/project.pbxproj"
text = pbx.read_text(encoding="utf-8")
check(text.count("{") == text.count("}"), "pbxproj braces unbalanced")
check(text.count("(") == text.count(")"), "pbxproj parens unbalanced")

defined = set(re.findall(r"^\t\t([A-F0-9]{24})(?:\s|$)", text, re.M))
referenced = set(re.findall(r"\b([A-F0-9]{24})\b", text))
undefined = referenced - defined
check(not undefined, "undefined pbxproj IDs: " + ", ".join(sorted(undefined)))
check("com.apple.product-type.app-extension" in text, "missing widget extension target")
check("dstSubfolderSpec = 13" in text, "missing Embed App Extensions phase")
check("INFOPLIST_FILE = QMSBoard/Info.plist" in text, "app Info.plist not set")
check("INFOPLIST_FILE = QMSWidget/Info.plist" in text, "widget Info.plist not set")
check("net.bitwhale.qmsboard" in text, "bundle id missing")

for plist in (ROOT / "QMSBoard/Info.plist", ROOT / "QMSWidget/Info.plist"):
    try:
        ET.parse(plist)
    except Exception as exc:
        errors.append(f"invalid XML {plist.name}: {exc}")

scheme = ROOT / "QMSBoard.xcodeproj/xcshareddata/xcschemes/QMSBoard.xcscheme"
try:
    ET.parse(scheme)
except Exception as exc:
    errors.append(f"invalid scheme XML: {exc}")

yaml = (ROOT / "codemagic.yaml").read_text(encoding="utf-8")
check("qms-ios-ipa:" in yaml, "workflow missing")
check("mac_mini_m2" in yaml, "runner missing")
check("qms-ios-release.ipa" in yaml, "artifact missing")
check("IOS_BAIDU_AK" not in yaml, "unexpected secret reference")
check("flutter" not in yaml.lower(), "unexpected Flutter dependency")

widget = (ROOT / "QMSWidget/QMSWidget.swift").read_text(encoding="utf-8")
for token in ("diandian-okx-real", "https://qms.gold/api/m/board",
              "StaticConfiguration", "supportedFamilies", "TimelineProvider",
              "PositionRows", "PriceBar", "DirectionBox"):
    check(token in widget, "widget missing token: " + token)

app = (ROOT / "QMSBoard/ContentView.swift").read_text(encoding="utf-8")
for token in ("https://qms.gold/m.html", "WKWebView", "MutationObserver",
              "WidgetCenter.shared.reloadAllTimelines"):
    check(token in app, "app missing token: " + token)

icon = ROOT / "QMSBoard/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
check(icon.exists() and icon.read_bytes()[:8] == b"\x89PNG\r\n\x1a\n", "missing/invalid app icon")

print(f"pbxproj IDs defined={len(defined)} referenced={len(referenced)}")
if errors:
    print("FAIL:")
    for e in errors:
        print("  -", e)
    sys.exit(1)
print("OK: QMS iOS source tree verified")
