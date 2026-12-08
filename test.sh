#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
clang -O2 -c Sources/Measure.c -o build/Measure.test.o
swiftc -swift-version 5 -import-objc-header Sources/Measure.h Sources/Files.swift Sources/InstallSource.swift Sources/CaskRemoval.swift Sources/Disk.swift Sources/Placement.swift Sources/DevCache.swift Sources/TrashBin.swift Sources/Permissions.swift Sources/Theme.swift Sources/HouseModel.swift Sources/Tidy.swift Sources/Relocation.swift Tests/Checks.swift build/Measure.test.o -o build/Checks
build/Checks "$@"
