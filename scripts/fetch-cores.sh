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
        # A cache-restored tree may already carry Mikan's patches (or a
        # half-finished state from a cancelled run whose cache was still
        # saved). Reset to the pristine pin so apply_patches in
        # build-cores.sh always starts from a known tree; built
        # frameworks live in Frameworks/, outside these trees, and
        # submodule directories are not removed by clean without -ff.
        git -C "$dir" checkout -- .
        git -C "$dir" clean -fd
        echo "$name already at $pin (tree reset to pristine)"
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
# GC/Wii experimental: Dolphin libretro core (GPL-2.0-or-later) from
# libretro/parallel-gx1, which ships a static Makefile with an
# ios-arm64 target and the CachedInterpreter CPU core. Required (not
# optional): GC and Wii must actually appear, so a fetch/build failure
# fails CI instead of silently omitting them. Mikan patches out
# JitArm64 (patches/dolphin/); see docs/JITLESS.md.
fetch dolphin https://github.com/libretro/parallel-gx1 694f9c5b1ebc1fc92205cf883da1832a9167ea78

# Wii U: MeloCafe (stossy11's Cemu fork, MPL-2.0), direct core (not
# libretro), interpreter only. Fetched when MIKAN_BUILD_WIIU=1 (CI
# enables it on push; see docs/WIIU.md). Without it the app ships
# without Wii U, never with a fake core.
if [ "${MIKAN_BUILD_WIIU:-0}" = "1" ]; then
    fetch melocafe https://github.com/stossy11/MeloCafe 37ef752d78127ebd67f2ca1c89db9e2f79fac485
    # Submodules the core build actually uses, shallow. xbyak_aarch64
    # is deliberately not fetched: patches/melocafe/ removes the JIT.
    git -C ThirdParty/Cores/melocafe submodule update --init --depth 1 \
        dependencies/ZArchive dependencies/cubeb \
        dependencies/Vulkan-Headers dependencies/imgui \
        dependencies/metal-cpp
    # vcpkg must NOT be shallow: manifest mode needs the pinned
    # builtin-baseline commit from its history, and upstream CMake
    # otherwise unshallows it mid-configure (a full-history fetch
    # inside the build step). Fetch it in full here, once; the CI
    # cores cache then carries it.
    git -C ThirdParty/Cores/melocafe submodule update --init \
        dependencies/vcpkg
    # The upstream SwiftUI app bundles a prebuilt MoltenVK.xcframework
    # (~hundreds of MB) that the core build never uses; Mikan provides
    # MoltenVK from the host app. Drop it so the CI cache stays small.
    rm -rf ThirdParty/Cores/melocafe/MeloCafe/MeloCafe/Depedencies
fi

# PS2 experimental: ARMSX2 (GPL-3.0, PCSX2 ARM64 fork). Upstream now
# ships a libretro core (pcsx2-libretro/, ENABLE_LIBRETRO) and an
# iOS/tvOS embedded build recipe (.gitlab-ci.yml +
# build-dependencies-embedded.sh), so MKLibretro is the bridge; the
# standalone iOS app (platforms/ios) is not used. OPT-IN
# (MIKAN_BUILD_PS2=1): the core is JIT-first upstream and its iOS
# presentation path is unfinished, so build-cores.sh builds/audits it
# non-fatally and only packages armsx2.framework once Mikan's
# interpreter-only + presentation patches exist (docs/PS2.md). PS2 is
# registered in-app but hidden unless that framework is present.
# Play! is rejected (JIT-only playable).
if [ "${MIKAN_BUILD_PS2:-0}" = "1" ]; then
    fetch armsx2 https://github.com/ARMSX2/ARMSX2 82ebc6e67e0362784e031b786cef1c755de454fb
    git -C ThirdParty/Cores/armsx2 submodule update --init --depth 1 --recursive || true
fi
