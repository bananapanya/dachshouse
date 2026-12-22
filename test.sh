#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/build/modulecache}"
clang -O2 -mmacosx-version-min=14.0 -c Sources/Measure.c -o build/Measure.test.o
clang -O2 -mmacosx-version-min=14.0 -fobjc-arc -c Sources/ChargeLimit.m -o build/ChargeLimit.test.o
checks=()
for file in Tests/*.swift; do
    if [[ "$file" != Tests/WindowChecks.swift ]]; then checks+=("$file"); fi
done
compile_checks() {
    swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" -whole-module-optimization -Onone -num-threads "$(sysctl -n hw.ncpu)" \
        -D HOUSE_TESTS -import-objc-header Sources/Bridge.h \
        Sources/*.swift "$@" build/Measure.test.o build/ChargeLimit.test.o
}
compile_checks "${checks[@]}" -o build/Checks
build/Checks "$@"

if [[ " $* " == *" --windows "* ]]; then
    compile_checks Tests/WindowChecks.swift -o build/WindowChecks
    build/WindowChecks
fi
