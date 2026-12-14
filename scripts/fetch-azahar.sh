#!/bin/sh
# Fetch the pinned Azahar core and apply Mikan's patches.
# The core is NOT vendored into this repository; it is cloned at build time
# (same approach as iRewind's FairPlayed fetch). Azahar is GPLv3-or-later;
# see THIRD_PARTY_NOTICES.md.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
DEST="$ROOT/ThirdParty/Azahar"
# Pinned upstream commit (2026-12-13). Update deliberately, then re-verify
# that every patch still applies and save states remain compatible.
COMMIT=73a6ea19a970cba077a99fe9deedaef07f264089
REPO=https://github.com/azahar-emu/azahar.git

if [ -d "$DEST/.git" ]; then
    echo "Azahar already fetched at $DEST"
    echo "Remove it first if you want a clean re-fetch."
    exit 0
fi

mkdir -p "$ROOT/ThirdParty"
git clone --filter=blob:none "$REPO" "$DEST"
cd "$DEST"
git checkout --quiet "$COMMIT"
git submodule update --init --recursive --depth 1

for patch in "$ROOT"/patches/*.patch; do
    echo "applying $(basename "$patch")"
    git apply "$patch"
done

echo "Azahar core ready: $DEST (commit ${COMMIT})"
echo "JIT code is excluded by the patch unconditionally (no sideload variant)."
