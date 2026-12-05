#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
mode="${1:-ordinary}"
case "$mode" in
    ordinary) scratch="$root/.build-native"; export DIF_NATIVE_QUIT_PROBE=0 ;;
    --quit) scratch="$root/.build-native-quit-probe"; export DIF_NATIVE_QUIT_PROBE=1 ;;
    *) echo "Usage: $0 [--quit]" >&2; exit 2 ;;
esac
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
# A real, throwaway repository; no user project or global Git setting is changed.
fixture="$stage/fixture"
mkdir -p "$fixture"
git -C "$fixture" init -q
printf '%s\n' 'let value = 1' > "$fixture/Changed.swift"
printf '%s\n' 'struct Plain {}' > "$fixture/Plain.swift"
git -C "$fixture" add Changed.swift Plain.swift
git -C "$fixture" -c user.name=Fixture -c user.email=fixture@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -qm fixture
printf '%s\n' 'let value = 2' > "$fixture/Changed.swift"
python3 -u - "$app/Contents/MacOS/HostProbe" "$fixture" "$mode" <<'PY'
import subprocess, sys
try:
    result = subprocess.run(sys.argv[1:], timeout=150)
except subprocess.TimeoutExpired:
    print("FAIL: native host probe exceeded 150 seconds")
    sys.exit(1)
sys.exit(result.returncode)
PY
