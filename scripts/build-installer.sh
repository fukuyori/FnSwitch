#!/bin/zsh
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
PROJECT_DIR="${SCRIPT_DIR:h}"
APP_PATH=""
OUTPUT_PATH=""
APP_SIGN_IDENTITY="Developer ID Application: Noriaki Fukuyori (Q6GG27UYG5)"
INSTALLER_SIGN_IDENTITY="Developer ID Installer: Noriaki Fukuyori (Q6GG27UYG5)"
NOTARY_PROFILE="notarytool"
NOTARIZE=1
BUILD_APP=1
CLEAN=0

usage() {
    cat <<'EOF'
Usage: scripts/build-installer.sh [options]

Build a macOS installer package that installs FnSwitch.app in /Applications.

Options:
  --output <path>          Package output path (default: dist/FnSwitch-<version>.pkg)
  --app <path>             App path (otherwise uses a temporary build output)
  --app-sign <identity>    Developer ID Application identity
  --installer-sign <id>    Developer ID Installer identity
  --notary-profile <name>  notarytool keychain profile (default: notarytool)
  --no-notarize            Build and sign without notarization
  --no-sign                Do not sign or notarize the app and package
  --no-build               Package an already-built app
  --clean                  Clean SwiftPM artifacts before building
  -h, --help               Show this help
EOF
}

while (( $# > 0 )); do
    case "$1" in
        --output)
            (( $# >= 2 )) || { print -u2 "Missing value for --output"; exit 2; }
            OUTPUT_PATH="$2"
            shift 2
            ;;
        --app)
            (( $# >= 2 )) || { print -u2 "Missing value for --app"; exit 2; }
            APP_PATH="$2"
            shift 2
            ;;
        --app-sign)
            (( $# >= 2 )) || { print -u2 "Missing value for --app-sign"; exit 2; }
            APP_SIGN_IDENTITY="$2"
            shift 2
            ;;
        --installer-sign)
            (( $# >= 2 )) || { print -u2 "Missing value for --installer-sign"; exit 2; }
            INSTALLER_SIGN_IDENTITY="$2"
            shift 2
            ;;
        --notary-profile)
            (( $# >= 2 )) || { print -u2 "Missing value for --notary-profile"; exit 2; }
            NOTARY_PROFILE="$2"
            shift 2
            ;;
        --no-notarize)
            NOTARIZE=0
            shift
            ;;
        --no-sign)
            APP_SIGN_IDENTITY=""
            INSTALLER_SIGN_IDENTITY=""
            NOTARIZE=0
            shift
            ;;
        --no-build)
            BUILD_APP=0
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

command -v pkgbuild >/dev/null || { print -u2 "pkgbuild is required."; exit 1; }
command -v productbuild >/dev/null || { print -u2 "productbuild is required."; exit 1; }
if (( NOTARIZE )); then
    [[ -n "$APP_SIGN_IDENTITY" && -n "$INSTALLER_SIGN_IDENTITY" ]] || {
        print -u2 "Notarization requires both application and installer signatures."
        exit 2
    }
    command -v xcrun >/dev/null || { print -u2 "xcrun is required for notarization."; exit 1; }
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PROJECT_DIR/Info.plist")"
PACKAGE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PROJECT_DIR/Info.plist").pkg"

if [[ -z "$OUTPUT_PATH" ]]; then
    OUTPUT_PATH="$PROJECT_DIR/dist/FnSwitch-$VERSION.pkg"
elif [[ "$OUTPUT_PATH" != /* ]]; then
    OUTPUT_PATH="$PWD/$OUTPUT_PATH"
fi

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/FnSwitch-package.XXXXXX")"
trap 'rm -rf "$TEMP_DIR"' EXIT

if [[ -z "$APP_PATH" ]]; then
    if (( BUILD_APP )); then
        APP_PATH="$TEMP_DIR/FnSwitch.app"
    else
        APP_PATH="$PROJECT_DIR/dist/FnSwitch.app"
    fi
elif [[ "$APP_PATH" != /* ]]; then
    APP_PATH="$PWD/$APP_PATH"
fi

if (( BUILD_APP )); then
    BUILD_ARGS=(--output "$APP_PATH")
    (( CLEAN )) && BUILD_ARGS+=(--clean)
    if [[ -n "$APP_SIGN_IDENTITY" ]]; then
        BUILD_ARGS+=(--sign "$APP_SIGN_IDENTITY")
    else
        BUILD_ARGS+=(--no-sign)
    fi
    "$SCRIPT_DIR/build.sh" "${BUILD_ARGS[@]}"
fi

[[ -d "$APP_PATH" ]] || { print -u2 "App not found: $APP_PATH"; exit 1; }
mkdir -p "${OUTPUT_PATH:h}"
rm -f "$OUTPUT_PATH"

COMPONENT_PACKAGE="$TEMP_DIR/FnSwitch-component.pkg"
DIST_FILE="$TEMP_DIR/Distribution.xml"
STAGING_ROOT="$TEMP_DIR/root"

# Package a staging copy. Passing the build output directly to pkgbuild can
# change its ownership to root:wheel, preventing the next build from replacing it.
mkdir -p "$STAGING_ROOT/Applications"
COPYFILE_DISABLE=1 ditto "$APP_PATH" "$STAGING_ROOT/Applications/FnSwitch.app"

PKG_ARGS=(
    --root "$STAGING_ROOT"
    --component-plist "$SCRIPT_DIR/components.plist"
    --install-location /
    --identifier "$PACKAGE_ID"
    --version "$VERSION"
)

# Avoid packaging Finder metadata and extended attributes as AppleDouble files.
COPYFILE_DISABLE=1 pkgbuild "${PKG_ARGS[@]}" "$COMPONENT_PACKAGE"

sed \
    -e "s/@VERSION@/$VERSION/g" \
    -e "s/@PACKAGE_ID@/$PACKAGE_ID/g" \
    "$SCRIPT_DIR/Distribution.xml.in" > "$DIST_FILE"

PRODUCT_ARGS=(
    --distribution "$DIST_FILE"
    --package-path "$TEMP_DIR"
)
[[ -n "$INSTALLER_SIGN_IDENTITY" ]] && PRODUCT_ARGS+=(--sign "$INSTALLER_SIGN_IDENTITY")
productbuild "${PRODUCT_ARGS[@]}" "$OUTPUT_PATH"

if [[ -n "$INSTALLER_SIGN_IDENTITY" ]]; then
    pkgutil --check-signature "$OUTPUT_PATH" >/dev/null
fi

if (( NOTARIZE )); then
    print "Submitting package for notarization..."
    xcrun notarytool submit "$OUTPUT_PATH" \
        --keychain-profile "$NOTARY_PROFILE" \
        --wait
    xcrun stapler staple "$OUTPUT_PATH"
    xcrun stapler validate "$OUTPUT_PATH"
    spctl --assess --type install --verbose "$OUTPUT_PATH"
fi

print "Created $OUTPUT_PATH"
