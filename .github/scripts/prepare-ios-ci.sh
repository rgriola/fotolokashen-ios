#!/bin/bash
set -euo pipefail

for file in fotolokashen/fotolokashen/Config.plist fotolokashen/Debug.xcconfig fotolokashen/Release.xcconfig; do
  if [ -e "$file" ]; then
    echo "Refusing to overwrite existing configuration: $file" >&2
    exit 1
  fi
done

cp Config.example.plist fotolokashen/fotolokashen/Config.plist
/usr/libexec/PlistBuddy -c 'Set :backendBaseURL https://ci.invalid' fotolokashen/fotolokashen/Config.plist
/usr/libexec/PlistBuddy -c 'Set :backendStagingURL https://ci.invalid' fotolokashen/fotolokashen/Config.plist
touch fotolokashen/Debug.xcconfig fotolokashen/Release.xcconfig
