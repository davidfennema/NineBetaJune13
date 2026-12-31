#!/bin/zsh
set -eu
cd "${0:A:h}/../.."
project=Nine.xcodeproj/project.pbxproj
change=Nine/ShareExtension/Build102.patch
[[ -f "$project" && -f "$change" && -f Nine/Persistence/ShareInbox.swift ]] || { echo "Missing Nine project or source files."; exit 1; }
if grep -q 'com.afterimage.camera.share;' "$project"; then
  echo "NineShare already appears in the project. No changes made."
  exit 0
fi
git apply --check "$change" || { echo "Project has changed. No changes made. Please review the patch."; exit 1; }
backup=$(mktemp -d "$HOME/Nine-project-backup.XXXXXX")
cp "$project" "$backup/project.pbxproj"
echo "Original project file saved to $backup"
git apply "$change"
plutil -lint "$project"
echo "NineShare added. Open Nine.xcodeproj and check Signing & Capabilities for both targets."
