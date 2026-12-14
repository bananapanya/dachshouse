#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
clang -O2 -c Sources/Measure.c -o build/Measure.test.o
clang -O2 -fobjc-arc -c Sources/ChargeLimit.m -o build/ChargeLimit.test.o
swiftc -swift-version 5 -import-objc-header Sources/Bridge.h \
    Sources/Battery.swift Sources/BatteryMonitor.swift \
    Sources/Memory.swift Sources/MemoryProcesses.swift Sources/MemoryMonitor.swift Sources/Diagnostics.swift \
    Sources/Files.swift Sources/InstallSource.swift Sources/CaskRemoval.swift Sources/Disk.swift Sources/SpaceHistory.swift \
    Sources/Placement.swift Sources/DevCache.swift Sources/TrashBin.swift Sources/Permissions.swift \
    Sources/Theme.swift Sources/HouseDelegate.swift Sources/HouseModel.swift Sources/WidgetOptions.swift \
    Sources/AppResources.swift Sources/MenuOptions.swift Sources/Activity.swift Sources/Network.swift Sources/Background.swift \
    Sources/Tidy.swift Sources/Relocation.swift \
    Tests/Checks.swift Tests/BatteryChecks.swift Tests/MemoryChecks.swift Tests/LifecycleChecks.swift Tests/AppResourceChecks.swift Tests/ActivityChecks.swift \
    Tests/DiagnosisChecks.swift build/Measure.test.o build/ChargeLimit.test.o -o build/Checks
build/Checks "$@"

if [[ " $* " == *" --windows "* ]]; then
    swiftc -swift-version 5 Sources/WindowVisibility.swift Tests/WindowChecks.swift -o build/WindowChecks
    build/WindowChecks
fi
