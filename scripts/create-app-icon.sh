#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
SOURCE="${1:-$PROJECT_DIR/Resources/AppIcon.png}"
OUTPUT="${2:-$PROJECT_DIR/Resources/AppIcon.icns}"

[[ -f "$SOURCE" ]] || { print -u2 "Icon source not found: $SOURCE"; exit 1; }
command -v sips >/dev/null || { print -u2 "sips is required."; exit 1; }
command -v python3 >/dev/null || { print -u2 "python3 is required."; exit 1; }

WIDTH="$(sips -g pixelWidth "$SOURCE" | awk '/pixelWidth/ { print $2 }')"
HEIGHT="$(sips -g pixelHeight "$SOURCE" | awk '/pixelHeight/ { print $2 }')"
if (( WIDTH < 1024 || HEIGHT < 1024 || WIDTH != HEIGHT )); then
    print -u2 "Icon source must be a square image of at least 1024 x 1024 pixels."
    exit 1
fi

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/FnSwitch-icon.XXXXXX")"
trap 'rm -rf "$TEMP_DIR"' EXIT
ICONSET="$TEMP_DIR/AppIcon.iconset"
mkdir -p "$ICONSET" "${OUTPUT:h}"

SIZES=(16 32 128 256 512)
for size in "${SIZES[@]}"; do
    sips -z "$size" "$size" "$SOURCE" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    retina=$(( size * 2 ))
    sips -z "$retina" "$retina" "$SOURCE" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done

python3 "$SCRIPT_DIR/png-to-icns.py" "$ICONSET" "$OUTPUT"
print "Created $OUTPUT"
