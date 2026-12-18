#!/bin/sh
# Fetch pinned libretro cores for non-3DS systems. Cores are not vendored
# in this repo; they are cloned at build time at exact commits, the same
# pattern as scripts/fetch-azahar.sh. A marker file records the pin set so
# CI caches invalidate when any pin changes.
set -eu
cd "$(dirname "$0")/.."
mkdir -p ThirdParty/Cores

fetch() {
    name="$1" repo="$2" pin="$3"
    dir="ThirdParty/Cores/$name"
    if [ -d "$dir/.git" ] && [ "$(git -C "$dir" rev-parse HEAD 2>/dev/null)" = "$pin" ]; then
        echo "$name already at $pin"
        return
    fi
    rm -rf "$dir"
    git clone --filter=blob:none --no-checkout "$repo" "$dir"
    git -C "$dir" checkout -q "$pin"
    echo "$name fetched at $pin"
}

# GB/GBC/GBA: mGBA (MPL-2.0), interpreter only.
fetch mgba https://github.com/mgba-emu/mgba d1ffd5840ab672d51bdbb772d28f761222cfead9
# NES: Mesen (GPLv3).
fetch mesen https://github.com/libretro/Mesen db07fcfce64cb09e95b4c61bff39d94c457eeddb
# SNES: bsnes (GPLv3). Snes9x is non-commercial and must not be used.
fetch bsnes https://github.com/libretro/bsnes-libretro f9344df74b3a6de49996cd4841038443ef595502

# DS: melonDS DS (GPLv3), JIT disabled at compile time for iOS.
fetch melonds https://github.com/JesseTG/melonds-ds f394adbacb5722ee97c1b37c8064da9a25818310
