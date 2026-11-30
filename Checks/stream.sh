#!/bin/bash
# Builds the app's streaming server together with its check and runs it on the
# build machine. The package's sources are compiled into the same module, so the
# server's import of the package is dropped.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
sed '/^import TorPlayerCore$/d' Sources/StreamServer.swift >"$work/StreamServer.swift"
cp Checks/main.swift "$work/main.swift"
swiftc -swift-version 5 -o "$work/check" Core/Sources/TorPlayerCore/*.swift "$work/StreamServer.swift" "$work/main.swift"
"$work/check"
