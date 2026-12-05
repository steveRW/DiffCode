#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$root/.build-native"
stage="$(mktemp -d "${TMPDIR:-/tmp}/diffcode-host-probe.XXXXXX")"
identity="com.ep.native.diffcode-probe.$(uuidgen | tr '[:upper:]' '[:lower:]')"
app="$stage/DiffCode Host Probe.app"
bundle="$app/Contents/PlugIns/DiffCodeNative.bundle"
cleanup() {
    defaults delete "$identity" >/dev/null 2>&1 || true
    defaults delete "$identity.diffcode" >/dev/null 2>&1 || true
    rm -rf "$stage" "$HOME/Library/Application Support/$identity.diffcode"
}
trap cleanup EXIT
swift build --package-path "$root" --scratch-path "$scratch" --product DiffCodeNative --jobs 4
bins="$(swift build --package-path "$root" --scratch-path "$scratch" --show-bin-path)"
mkdir -p "$app/Contents/MacOS" "$bundle/Contents/MacOS"
cp "$bins/libDiffCodeNative.dylib" "$bundle/Contents/MacOS/DiffCodeNative"
python3 - "$app" "$bundle" "$identity" <<'PY'
import plistlib, sys
from pathlib import Path
app, bundle = map(Path, sys.argv[1:3])
identity = sys.argv[3]
for path, info in [
    (app, dict(CFBundleIdentifier=identity, CFBundleName="DiffCode Host Probe",
               CFBundleExecutable="HostProbe", CFBundlePackageType="APPL",
               CFBundleVersion="1", CFBundleShortVersionString="1.0")),
    (bundle, dict(CFBundleIdentifier=identity+".module", CFBundleName="DiffCodeNative",
                  CFBundleExecutable="DiffCodeNative", CFBundlePackageType="BNDL",
                  NSPrincipalClass="NativeDiffCodeModule"))
]:
    with (path / "Contents/Info.plist").open("wb") as stream:
        plistlib.dump(info, stream)
PY
xcrun swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
  "$root/Scripts/NativeHostProbe.swift" -o "$app/Contents/MacOS/HostProbe"
codesign --force --sign - "$bundle"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
python3 -u - "$app/Contents/MacOS/HostProbe" <<'PY'
import subprocess, sys
try:
    result = subprocess.run(sys.argv[1:], timeout=60)
except subprocess.TimeoutExpired:
    print("FAIL: native host probe exceeded 60 seconds")
    sys.exit(1)
sys.exit(result.returncode)
PY
