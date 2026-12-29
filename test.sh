#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
swiftc -swift-version 6 -warnings-as-errors -parse-as-library Sources/{AppSettings,Command,Native,VideoCache,Schedule,Model}.swift Tests/*.swift -o .build/QueueTests
.build/QueueTests
swift build
