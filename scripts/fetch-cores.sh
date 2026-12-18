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

# N64: Mupen64Plus-Next (GPL-2.0-or-later). ios-arm64 target builds
# with WITH_DYNAREC empty (cached interpreter) and GLES3 GLideN64.
fetch mupen64 https://github.com/libretro/mupen64plus-libretro-nx 8623e490a8773fcb6c10f424cebbdb0ac44e88ea
# PS1: SwanStation (GPLv3), interpreter execution mode.
fetch swanstation https://github.com/libretro/swanstation c79458aa0b1ec2b19705e4d1f2a9971db9b2590e
# PSP: PPSSPP (GPL-2.0-or-later), IR interpreter (no JIT).
fetch ppsspp https://github.com/hrydgard/ppsspp cff8ff8fc30f6402ce731dc8cd92848865925974
git -C ThirdParty/Cores/ppsspp submodule update --init --depth 1 --recursive
# GC/Wii experimental: Dolphin libretro (GPLv2), Cached Interpreter.
# Optional: no iOS build is published upstream; if the build fails the
# app ships without GC/Wii rather than with a fake core.
fetch dolphin https://github.com/libretro/dolphin 255dd775a7b32dd3f92fb6f82a82d2bcf93f8bc0 || true

# Wii U experimental: MeloCafe (stossy11's Cemu fork, MPL-2.0), direct
# core (not libretro), interpreter only. OPT-IN: only fetched when
# MIKAN_BUILD_WIIU=1, because the tree + vcpkg submodules are large and
# the iOS build is not yet verified in Mikan CI (see docs/WIIU.md).
# Without it the app ships without Wii U, never with a fake core.
if [ "${MIKAN_BUILD_WIIU:-0}" = "1" ]; then
    fetch melocafe https://github.com/stossy11/MeloCafe 37ef752d78127ebd67f2ca1c89db9e2f79fac485
    git -C ThirdParty/Cores/melocafe submodule update --init --depth 1 --recursive
fi
