#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
CONFIGURATION="release"
OUTPUT_PATH="$PROJECT_DIR/dist/FnSwitch.app"
SIGN_IDENTITY="-"
CLEAN=0

usage() {
    cat <<'EOF'
Usage: scripts/build.sh [options]

Build FnSwitch.app.

Options:
  --configuration <release|debug>  Build configuration (default: release)
  --output <path>                  App output path (default: dist/FnSwitch.app)
  --sign <identity>                Code-signing identity (default: ad-hoc signing)
  --no-sign                        Do not code sign the app
  --clean                          Remove SwiftPM build artifacts first
  -h, --help                       Show this help
EOF
}

while (( $# > 0 )); do
    case "$1" in
        --configuration)
            (( $# >= 2 )) || { print -u2 "Missing value for --configuration"; exit 2; }
            CONFIGURATION="$2"
            shift 2
            ;;
        --output)
            (( $# >= 2 )) || { print -u2 "Missing value for --output"; exit 2; }
            OUTPUT_PATH="$2"
            shift 2
            ;;
        --sign)
            (( $# >= 2 )) || { print -u2 "Missing value for --sign"; exit 2; }
            SIGN_IDENTITY="$2"
            shift 2
            ;;
        --no-sign)
            SIGN_IDENTITY=""
            shift
            ;;
        --clean)
            CLEAN=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            print -u2 "Unknown option: $1"
            usage >&2
            exit 2
            ;;
    esac
done

if [[ "$CONFIGURATION" != "release" && "$CONFIGURATION" != "debug" ]]; then
    print -u2 "Configuration must be 'release' or 'debug'."
    exit 2
fi

command -v swift >/dev/null || { print -u2 "swift is required."; exit 1; }
command -v plutil >/dev/null || { print -u2 "plutil is required."; exit 1; }

if [[ "$OUTPUT_PATH" != /* ]]; then
    OUTPUT_PATH="$PWD/$OUTPUT_PATH"
fi

BUILD_DIR="$PROJECT_DIR/.build"
MODULE_CACHE="$BUILD_DIR/ModuleCache"
export CLANG_MODULE_CACHE_PATH="$MODULE_CACHE"
export SWIFTPM_MODULECACHE_OVERRIDE="$MODULE_CACHE"

if (( CLEAN )); then
    swift package --package-path "$PROJECT_DIR" clean
fi

swift build \
    --package-path "$PROJECT_DIR" \
    --scratch-path "$BUILD_DIR" \
    --disable-sandbox \
    --configuration "$CONFIGURATION"

BIN_DIR="$(swift build \
    --package-path "$PROJECT_DIR" \
    --scratch-path "$BUILD_DIR" \
    --configuration "$CONFIGURATION" \
    --show-bin-path)"

[[ -x "$BIN_DIR/FnSwitch" ]] || { print -u2 "Built executable was not found."; exit 1; }
[[ -f "$PROJECT_DIR/Resources/AppIcon.icns" ]] || {
    print -u2 "App icon was not found. Run scripts/create-app-icon.sh first."
    exit 1
}
plutil -lint "$PROJECT_DIR/Info.plist" >/dev/null

if [[ -e "$OUTPUT_PATH" && ! -O "$OUTPUT_PATH" ]]; then
    print -u2 "Cannot replace $OUTPUT_PATH because it is owned by another user."
    print -u2 "Restore ownership once with: sudo chown -R \"$(id -un):$(id -gn)\" \"$OUTPUT_PATH\""
    exit 1
fi
rm -rf "$OUTPUT_PATH"
mkdir -p "$OUTPUT_PATH/Contents/MacOS"
mkdir -p "$OUTPUT_PATH/Contents/Resources"
cp "$BIN_DIR/FnSwitch" "$OUTPUT_PATH/Contents/MacOS/FnSwitch"
cp "$PROJECT_DIR/Info.plist" "$OUTPUT_PATH/Contents/Info.plist"
cp "$PROJECT_DIR/Resources/AppIcon.icns" "$OUTPUT_PATH/Contents/Resources/AppIcon.icns"
# Build outputs should not inherit Finder/quarantine metadata from the source tree.
xattr -cr "$OUTPUT_PATH"

if [[ -n "$SIGN_IDENTITY" ]]; then
    command -v codesign >/dev/null || { print -u2 "codesign is required for signing."; exit 1; }
    SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
    if [[ "$SIGN_IDENTITY" == "-" ]]; then
        SIGN_ARGS+=(--timestamp=none)
    else
        SIGN_ARGS+=(--timestamp --options runtime)
    fi
    codesign "${SIGN_ARGS[@]}" "$OUTPUT_PATH"
    codesign --verify --strict "$OUTPUT_PATH"
fi

print "Created $OUTPUT_PATH"
