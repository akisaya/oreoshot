#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14" -parse-as-library \
  Sources/OreoShot/{Artwork,AutoScroll,ImageTransform,ImageExport,Canvas,Capture,CaptureMenu,CaptureTools,ClipboardImage,ClipEncoder,ColorLoupe,ColorPicker,Crop,History,HotKeys,PickerSession,Pin,Recording,ScrollCapture,ScrollHUD,ScrollStitcher,SelectionOverlay,Studio,Workspace}.swift \
  Tests/Regression.swift Tests/FeatureRegression.swift Tests/ScrollRegression.swift -o .build/regression
.build/regression
