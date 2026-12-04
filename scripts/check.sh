#!/bin/bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
/usr/bin/swift run --package-path "$PROJECT_ROOT" StickyCoreChecks
/usr/bin/swift build --package-path "$PROJECT_ROOT" --product OutputSticky
BIN_DIR="$(/usr/bin/swift build --package-path "$PROJECT_ROOT" --show-bin-path)"
/usr/bin/python3 "$PROJECT_ROOT/scripts/check-single-instance.py" "$BIN_DIR/StickyCoreChecks"
"$BIN_DIR/OutputSticky" --check-local
/usr/bin/python3 "$PROJECT_ROOT/scripts/check-llm-mock.py" "$BIN_DIR/OutputSticky"
/usr/bin/python3 - "$PROJECT_ROOT/templates" <<'PY'
import json, pathlib, sys
root = pathlib.Path(sys.argv[1])
valid_colors = {"purple", "blue", "green", "amber", "coral", "teal", "slate"}
files = sorted(root.rglob("*.json"))
assert len(files) >= 14, f"Expected at least 14 template JSONs, found {len(files)}"
for path in files:
    data = json.loads(path.read_text(encoding="utf-8"))
    assert data.get("version") == 1, f"{path}: invalid version"
    assert data.get("id") and data.get("name"), f"{path}: missing id/name"
    boards = data["boards"]
    assert boards.get("version") == 1, f"{path}: invalid boards version"
    for slot in ("research", "policy", "daily"):
        cfg = boards[slot]
        assert cfg["title"].strip(), f"{path}: empty title for {slot}"
        assert cfg["color"] in valid_colors, f"{path}: invalid color {cfg['color']}"
print(f"Validated {len(files)} occupational template JSON files")
PY
