#!/bin/sh
set -eu

prism_package_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$prism_package_dir"
prism_validation_dir=$(mktemp -d)
trap 'rm -rf "$prism_validation_dir"' EXIT HUP INT TERM
./scripts/build_validation.sh "$prism_validation_dir/upstream-regressions" Validation/UpstreamRegressionTest.cpp
"$prism_validation_dir/upstream-regressions" "$prism_package_dir/Validation"
