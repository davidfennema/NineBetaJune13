#!/bin/zsh
# Run core sharing checks on a Mac using its UIKit/Mac Catalyst runtime.
# Does not launch a simulator or touch the installed Nine app's rolls.
set -eu
cd "$(dirname "$0")/.."
check_dir=$(mktemp -d /tmp/nine-sharing-checks.XXXXXX)
trap 'rm -rf "$check_dir"' EXIT
sdk=$(xcrun --sdk macosx --show-sdk-path)
xcrun --sdk macosx swiftc -D NINE_INBOX -swift-version 5 -parse-as-library \
  -target "$(uname -m)-apple-ios18.0-macabi" -sdk "$sdk" \
  -module-cache-path "$check_dir/modules" \
  -F "$sdk/System/iOSSupport/System/Library/Frameworks" \
  -I "$sdk/System/iOSSupport/usr/include" \
  Persistence/*.swift Processing/GridRenderer.swift Processing/BlendEngine.swift \
  Roll/*.swift Tests/RollSharingChecks.swift -o "$check_dir/checks"
"$check_dir/checks"
