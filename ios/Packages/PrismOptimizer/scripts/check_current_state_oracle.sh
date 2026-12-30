#!/bin/sh
set -eu

prism_package_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$prism_package_dir"

prism_validation_dir=$(mktemp -d)
trap 'rm -rf "$prism_validation_dir"' EXIT HUP INT TERM
prism_stride=1
[ "$#" -le 1 ] || { printf '%s\n' "Expected at most one validation mode" >&2; exit 2; }
case "${1:-}" in
    "") set -- ;;
    --force-branch|--force-mip|--force-mip-all)
        # Change only a temporary copy, so this deliberately slower oracle
        # cannot alter the shipping solver or its normal small-state fast path.
        python3 - "$prism_package_dir/Sources/CPrismOptimizer/PrismOptimizer.cpp" "$prism_validation_dir/PrismOptimizer.cpp" "$1" <<'PY'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
limits = {"constexpr uint32_t kMaximumStates = 1u << 16;": "constexpr uint32_t kMaximumStates = 0;"}
if sys.argv[3] != "--force-branch":
    limits["int remainingRelaxations = 512;"] = "int remainingRelaxations = 0;"
for original, replacement in limits.items():
    if source.count(original) != 1:
        raise SystemExit(f"Cannot identify exactly one solver limit: {original}")
    source = source.replace(original, replacement)
Path(sys.argv[2]).write_text(source)
PY
        if [ "$1" = "--force-mip" ]; then prism_stride=17; fi
        set -- "$prism_validation_dir/PrismOptimizer.cpp"
        ;;
    *) printf '%s\n' "Usage: $0 [--force-branch|--force-mip|--force-mip-all]" >&2; exit 2 ;;
esac

./scripts/build_validation.sh "$prism_validation_dir/current-state-oracle" Validation/CurrentStateOracle.cpp "$@"
"$prism_validation_dir/current-state-oracle" "$prism_stride"
