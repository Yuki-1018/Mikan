#!/bin/sh
# Fetch the pinned Azahar core and apply Mikan's patches.
# The core is NOT vendored into this repository; it is cloned at build time
# (same approach as iRewind's FairPlayed fetch). Azahar is GPLv3-or-later;
# see THIRD_PARTY_NOTICES.md.
#
# CI caches ThirdParty/Azahar. To make sure a changed pin or patch can never
# be masked by a stale cache, the fetched tree carries a marker with the
# commit and the hash of every patch; on mismatch the tree is wiped and
# re-fetched from scratch.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
DEST="$ROOT/ThirdParty/Azahar"
# Pinned upstream commit (2026-12-13). Update deliberately, then re-verify
# that every patch still applies and save states remain compatible.
COMMIT=73a6ea19a970cba077a99fe9deedaef07f264089
REPO=https://github.com/azahar-emu/azahar.git

PATCH_HASH=$(cat "$ROOT"/patches/*.patch | shasum -a 256 | cut -d' ' -f1)
MARKER="$DEST/.mikan-fetch-marker"
WANT="$COMMIT $PATCH_HASH"

if [ -f "$MARKER" ] && [ "$(cat "$MARKER")" = "$WANT" ]; then
    echo "Azahar already fetched and patched (commit ${COMMIT}, patches current)."
    exit 0
fi

if [ -d "$DEST" ]; then
    echo "Existing Azahar tree does not match pin/patches; re-fetching clean."
    rm -rf "$DEST"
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

printf '%s' "$WANT" > "$MARKER"
echo "Azahar core ready: $DEST (commit ${COMMIT})"
echo "JIT code is excluded by the patch unconditionally (no sideload variant)."
