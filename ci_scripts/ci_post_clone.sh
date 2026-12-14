#!/bin/sh

# ci_post_clone.sh
# Runs automatically after Xcode Cloud clones the repository.
# GitHub Actions also runs it before building.

set -e

REPO_ROOT="$(dirname "$0")/.."

# Trust only the MLX tokenizer macro at the revision locked by the project.
if [ "${GITHUB_ACTIONS:-}" = true ] || [ -n "${CI_XCODE_CLOUD:-}" ]; then
    python3 - "$REPO_ROOT/openclient-llm.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved" <<'PY'
import json, sys
from pathlib import Path

pins = json.loads(Path(sys.argv[1]).read_text())["pins"]
mlx = next(pin for pin in pins if pin["identity"] == "mlx-swift-lm"
           and pin["location"] == "https://github.com/ml-explore/mlx-swift-lm")
macros = Path.home() / "Library/org.swift.swiftpm/security/macros.json"
macros.parent.mkdir(parents=True, exist_ok=True)
macros.write_text(json.dumps([{
    "packageIdentity": mlx["identity"],
    "targetName": "MLXHuggingFaceMacros",
    "fingerprint": mlx["state"]["revision"]
}]))
PY
fi
