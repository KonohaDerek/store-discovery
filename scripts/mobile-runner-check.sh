#!/usr/bin/env bash
# Checks that the committed mobile runners carry the platform registrations
# the app depends on: the store-discovery://store deep link, location
# permissions, INTERNET, the Maps API key wiring, and Flutter deep linking
# turned off so app_links receives the link.
#
# Run from anywhere after `flutter build apk --debug` in mobile/. It needs
# ANDROID_HOME (for aapt2) and python3, so run it in the DevContainer or CI.
# Set MAPS_API_KEY to the key the APK was built with to also check that the
# key reached the manifest.
#
# Usage: scripts/mobile-runner-check.sh [APK] [INFO_PLIST]
# Defaults: mobile/build/app/outputs/flutter-apk/app-debug.apk and
# mobile/ios/Runner/Info.plist, relative to the repository root. INTERNET is
# also checked in the source main manifest, since debug APKs always carry it.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
apk="${1:-$repo_root/mobile/build/app/outputs/flutter-apk/app-debug.apk}"
plist="${2:-$repo_root/mobile/ios/Runner/Info.plist}"
main_manifest="$repo_root/mobile/android/app/src/main/AndroidManifest.xml"

fail() {
  echo "mobile runner check failed: $*" >&2
  exit 1
}

[[ -f "$apk" ]] || fail "APK not found at $apk; run 'flutter build apk --debug' in mobile/ first"
[[ -f "$plist" ]] || fail "Info.plist not found at $plist"
[[ -n "${ANDROID_HOME:-}" ]] || fail "ANDROID_HOME is not set"

aapt2="$(find "$ANDROID_HOME/build-tools" -mindepth 2 -maxdepth 2 -name aapt2 -type f 2>/dev/null | sort -V | tail -n 1 || true)"
[[ -n "$aapt2" ]] || fail "no aapt2 under $ANDROID_HOME/build-tools"

manifest="$("$aapt2" dump xmltree --file AndroidManifest.xml "$apk")" ||
  fail "aapt2 could not read the manifest from $apk"

MANIFEST="$manifest" python3 - "$plist" "$main_manifest" <<'PY'
import os
import plistlib
import re
import sys
import xml.etree.ElementTree as ElementTree

errors = []

# aapt2 prints one node per line, nested by two-space indentation:
#   E: activity (line=6)
#     A: http://schemas.android.com/apk/res/android:name(0x01010003)="..." (Raw: "...")
element = re.compile(r"^( *)E: (\S+)")
attribute = re.compile(r"^( *)A: (?:\S*:)?(\w+)(?:\(0x[0-9a-f]+\))?=(.*)$")


def attribute_value(raw):
    raw = re.sub(r' \(Raw: ".*"\)$', "", raw)
    if raw.startswith('"') and raw.endswith('"'):
        return raw[1:-1]
    return raw


def parse(text):
    root = {"tag": "root", "attrs": {}, "children": []}
    stack = [(-1, root)]
    for line in text.splitlines():
        if match := element.match(line):
            depth = len(match.group(1))
            while stack[-1][0] >= depth:
                stack.pop()
            node = {"tag": match.group(2), "attrs": {}, "children": []}
            stack[-1][1]["children"].append(node)
            stack.append((depth, node))
        elif match := attribute.match(line):
            stack[-1][1]["attrs"][match.group(2)] = attribute_value(match.group(3))
    return root


def walk(node):
    yield node
    for child in node["children"]:
        yield from walk(child)


nodes = list(walk(parse(os.environ["MANIFEST"])))

permissions = {n["attrs"].get("name") for n in nodes if n["tag"] == "uses-permission"}
for permission in (
    "android.permission.INTERNET",
    "android.permission.ACCESS_COARSE_LOCATION",
    "android.permission.ACCESS_FINE_LOCATION",
):
    if permission not in permissions:
        errors.append(f"APK manifest lacks uses-permission {permission}")

# The debug manifest adds INTERNET to every debug APK, so only the source
# main manifest shows whether release builds get it.
android_name = "{http://schemas.android.com/apk/res/android}name"
main_permissions = {
    element.get(android_name)
    for element in ElementTree.parse(sys.argv[2]).getroot().iter("uses-permission")
}
if "android.permission.INTERNET" not in main_permissions:
    errors.append(f"{sys.argv[2]} lacks uses-permission android.permission.INTERNET")

link_filters = [
    f
    for f in nodes
    if f["tag"] == "intent-filter"
    and any(
        d["tag"] == "data"
        and d["attrs"].get("scheme") == "store-discovery"
        and d["attrs"].get("host") == "store"
        for d in f["children"]
    )
]
if not link_filters:
    errors.append("APK manifest has no intent-filter for store-discovery://store")
for f in link_filters:
    actions = {c["attrs"].get("name") for c in f["children"] if c["tag"] == "action"}
    categories = {c["attrs"].get("name") for c in f["children"] if c["tag"] == "category"}
    if "android.intent.action.VIEW" not in actions:
        errors.append("store-discovery intent-filter lacks action VIEW")
    for category in ("android.intent.category.DEFAULT", "android.intent.category.BROWSABLE"):
        if category not in categories:
            errors.append(f"store-discovery intent-filter lacks category {category}")

meta = {n["attrs"].get("name"): n["attrs"].get("value") for n in nodes if n["tag"] == "meta-data"}
if meta.get("flutter_deeplinking_enabled") != "false":
    errors.append(
        "APK manifest flutter_deeplinking_enabled is "
        f"{meta.get('flutter_deeplinking_enabled')!r}, expected 'false'"
    )
if "com.google.android.geo.API_KEY" not in meta:
    errors.append("APK manifest lacks meta-data com.google.android.geo.API_KEY")
expected_key = os.environ.get("MAPS_API_KEY", "")
if expected_key and meta.get("com.google.android.geo.API_KEY") != expected_key:
    errors.append(
        "APK manifest Maps key is "
        f"{meta.get('com.google.android.geo.API_KEY')!r}, expected MAPS_API_KEY {expected_key!r}"
    )

plist_path = sys.argv[1]
try:
    with open(plist_path, "rb") as handle:
        info = plistlib.load(handle)
except Exception as error:
    errors.append(f"{plist_path} is not a valid plist: {error}")
    info = None

if info is not None:
    if not info.get("NSLocationWhenInUseUsageDescription"):
        errors.append("Info.plist lacks NSLocationWhenInUseUsageDescription")
    schemes = [
        scheme
        for url_type in info.get("CFBundleURLTypes", [])
        for scheme in url_type.get("CFBundleURLSchemes", [])
    ]
    if "store-discovery" not in schemes:
        errors.append(f"Info.plist CFBundleURLSchemes {schemes} lacks store-discovery")
    if info.get("FlutterDeepLinkingEnabled") is not False:
        errors.append(
            f"Info.plist FlutterDeepLinkingEnabled is {info.get('FlutterDeepLinkingEnabled')!r}, expected false"
        )
    if info.get("GMSApiKey") != "$(MAPS_API_KEY)":
        errors.append(f"Info.plist GMSApiKey is {info.get('GMSApiKey')!r}, expected '$(MAPS_API_KEY)'")

if errors:
    for error in errors:
        print(f"mobile runner check failed: {error}", file=sys.stderr)
    sys.exit(1)
PY

echo "mobile runner check passed"
