#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
/usr/bin/swift run --package-path "$PROJECT_ROOT" StickyCoreChecks
/usr/bin/swift build --package-path "$PROJECT_ROOT" --product OutputSticky
BIN_DIR="$(/usr/bin/swift build --package-path "$PROJECT_ROOT" --show-bin-path)"
/usr/bin/python3 "$PROJECT_ROOT/scripts/check-single-instance.py" "$BIN_DIR/StickyCoreChecks"
"$BIN_DIR/OutputSticky" --check-local
