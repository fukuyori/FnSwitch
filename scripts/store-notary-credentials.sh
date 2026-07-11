#!/bin/zsh
set -euo pipefail

# Apple requires an app-specific password. notarytool asks for it securely and
# stores the resulting credentials in the login keychain, not in this project.
xcrun notarytool store-credentials "notarytool" \
    --apple-id "fukuyori.n@me.com" \
    --team-id "Q6GG27UYG5"
