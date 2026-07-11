#!/bin/zsh
set -euo pipefail

# Backwards-compatible entry point. New automation should use scripts/build.sh.
SCRIPT_DIR="${0:A:h}"
exec "$SCRIPT_DIR/scripts/build.sh" "$@"
