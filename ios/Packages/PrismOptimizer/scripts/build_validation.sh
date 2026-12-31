#!/bin/sh
# Run from the package root. The first argument is the output executable.
set -eu
output=$1
shift
swift build -c release --product CPrismOptimizer
prism_bin_dir=$(swift build -c release --show-bin-path)
prism_library="$prism_bin_dir/libCPrismOptimizer.a"
# Xcode's SwiftPM backend exposes its product folder via this path.
if [ ! -f "$prism_library" ]; then
    prism_library=".build/out/Products/Release/libCPrismOptimizer.a"
fi
xcrun clang++ -std=c++20 -O2 -mmacosx-version-min=13.0 \
    -I Sources/CPrismOptimizer/include \
    -isystem "Sources/CHighs/include" \
    "$@" "$prism_library" -o "$output"
