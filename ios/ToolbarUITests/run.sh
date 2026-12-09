#!/usr/bin/env bash
set -euo pipefail
DEVICE_ID=$(python3 ios/ToolbarUITests/select-simulator.py)
if ! xcodebuild -project ios/FamilyPhotoAssistant.xcodeproj -scheme AlbumToolbarRegression -configuration Debug -destination "platform=iOS Simulator,id=$DEVICE_ID" -parallel-testing-enabled NO -derivedDataPath ios/toolbar-ui-build -resultBundlePath ios/toolbar-ui-results.xcresult CODE_SIGNING_ALLOWED=NO test > ios/toolbar-ui-run.log 2>&1; then
  tail -n 120 ios/toolbar-ui-run.log
  exit 1
fi
tail -n 35 ios/toolbar-ui-run.log
