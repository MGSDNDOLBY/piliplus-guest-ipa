#!/usr/bin/env bash
# 本地(macOS)构建未签名 IPA。用法: ./build_local.sh <PiliPlus 源码根目录>
# 前置: Xcode 26+, Flutter 3.44.2 (见 pubspec.yaml), pwsh
set -euo pipefail

SRC="${1:-}"
if [[ -z "$SRC" || ! -f "$SRC/pubspec.yaml" ]]; then
  echo "用法: $0 <PiliPlus 源码根目录>" >&2
  exit 1
fi
SRC="$(cd "$SRC" && pwd)"
HERE="$(cd "$(dirname "$0")" && pwd)"
BN="${BUILD_NUMBER:-5052}"

python3 "$HERE/apply_patch.py" "$SRC"
cd "$SRC"

sed -i '' "s/^version: .*/version: 2.0.9+$BN/" pubspec.yaml
printf '{"pili.name":"2.0.9","pili.code":%s,"pili.hash":"guest-local","pili.time":0}\n' "$BN" > pili_release.json

pwsh -File lib/scripts/patch.ps1 iOS

flutter build ios --release --no-codesign --dart-define-from-file=pili_release.json
ln -sf ./build/ios/iphoneos Payload
find Payload/Runner.app/Frameworks -type d -name "*.framework" -exec codesign --force --sign - --preserve-metadata=identifier,entitlements {} \;
zip -r9 "PiliPlus_ios_2.0.9_guest+$BN.ipa" Payload/Runner.app
echo "DONE: $SRC/PiliPlus_ios_2.0.9_guest+$BN.ipa"
