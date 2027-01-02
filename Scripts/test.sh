#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14" -parse-as-library -D REGRESSION_TESTS \
  Sources/OreoShot/*.swift Tests/*.swift -o .build/regression
.build/regression
