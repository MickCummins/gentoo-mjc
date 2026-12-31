#!/usr/bin/env bash
set -euo pipefail

if [[ $EUID -ne 0 ]]; then
    echo "Run this script as root (e.g., sudo $0)"
    exit 1
fi

SET_DIR="/etc/portage/sets"
SET_FILE="${SET_DIR}/kde-kids"
USE_DIR="/etc/portage/package.use"
USE_FILE="${USE_DIR}/kde-kids"

mkdir -p "${SET_DIR}" "${USE_DIR}"

# Active USE flags only; block webengine so qtwebengine and libva[X] stay out
cat << 'USEEOF' > "${USE_FILE}"
kde-apps/kanagram speech
kde-apps/kdeedu-meta -webengine
kde-apps/marble -webengine
USEEOF

# Curated kids & early-learning set (no university tools, no qtwebengine/nodejs)
cat << 'SETEOF' > "${SET_FILE}"
# Core standalone kids suite
games-kids/gcompris

# Kids & primary-school KDE Edu apps
kde-apps/blinken
kde-apps/kanagram
kde-apps/kbruch
kde-apps/kgeography
kde-apps/khangman
kde-apps/klettres
kde-apps/ktouch
kde-apps/kturtle
kde-apps/kwordquiz

# Kids & casual KDE games (includes KTuberling, which is not in kdeedu-meta)
kde-apps/ktuberling
kde-apps/kfourinline
kde-apps/kdiamond
kde-apps/kgoldrunner
SETEOF

echo "Configured USE flags at ${USE_FILE}"
echo "Created Portage set at ${SET_FILE}"

if command -v snapper >/dev/null 2>&1; then
    snapper -c root create --description "Pre @kde-kids install"
fi

emerge --ask --verbose --noreplace --changed-use @kde-kids
