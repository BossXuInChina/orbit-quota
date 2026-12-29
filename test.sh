#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
swiftc -swift-version 5 -enable-bare-slash-regex Sources/{Core,Subscriptions,BrowserLogin,Mark,Menu,Model,Panel,GrokProbe,CLIUpdates}.swift Tests/Checks.swift -o build/check
build/check "$@"
swiftc -swift-version 5 -enable-bare-slash-regex Sources/{Core,Subscriptions,BrowserLogin,Mark,Menu,Model,Panel,GrokProbe,CLIUpdates}.swift Tests/LoginChecks.swift -o build/login-check
build/login-check
swiftc Sources/Usage.swift Tests/UsageChecks.swift -o build/usage-tests
build/usage-tests
/usr/bin/python3 -IB Tests/CollectorChecks.py
/usr/bin/python3 -IB Tests/CLIChecks.py
