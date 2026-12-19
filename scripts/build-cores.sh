#!/bin/sh
# Build libretro cores as embedded frameworks for iOS arm64.
# Output: Frameworks/<name>.framework/<name> (+ Info.plist), copied into
# the app bundle by a CMake post-build step. Each core is a separate
# framework so retro_* symbols never collide and cores can be dlopen'ed
# individually. No JIT code is built: these cores are interpreter-only.
set -eu
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
export CC="$(xcrun --sdk iphoneos -f clang)"
export CXX="$(xcrun --sdk iphoneos -f clang++)"
JOBS="$(sysctl -n hw.ncpu)"
mkdir -p Frameworks

package() {
    name="$1" dylib="$2"
    fw="Frameworks/$name.framework"
    rm -rf "$fw"
    mkdir -p "$fw"
    cp "$dylib" "$fw/$name"
    chmod +x "$fw/$name"
    cat > "$fw/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>$name</string>
	<key>CFBundleIdentifier</key><string>com.yuki1018.mikan.core.$name</string>
	<key>CFBundleName</key><string>$name</string>
	<key>CFBundlePackageType</key><string>FMWK</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>MinimumOSVersion</key><string>17.0</string>
</dict>
</plist>
EOF
    echo "packaged $fw"
}

# apply_patches <core-dir> <patch-dir>: idempotent git-apply of
# Mikan's patches for a fetched core tree; failure is fatal.
apply_patches() {
    (
        cd "$1"
        for patch in "$ROOT"/patches/"$2"/*.patch; do
            [ -e "$patch" ] || continue
            if err=$(git apply --check -v "$patch" 2>&1); then
                git apply "$patch"
            elif git apply --reverse --check "$patch" 2>/dev/null; then
                echo "$2: patch $(basename "$patch") already applied"
            else
                # Surface git's own error (which file/hunk failed);
                # suppressing it made cache-poisoned trees and real
                # context drift indistinguishable in CI annotations.
                echo "$2: patch $(basename "$patch") does not apply" >&2
                echo "$err" >&2
                # ::error:: puts git's error in the CI annotations
                # verbatim (flattened); the workflow grep tail is
                # flooded by compiler "Error.cpp" false positives.
                echo "::error::$2: patch $(basename "$patch") does not apply: $(printf %s "$err" | sed 's/%/%25/g' | tr '\n' ' ')"
                exit 1
            fi
        done
    )
}

# Patch preflight: apply patches for mupen64/swanstation/dolphin/melocafe before
# any long build. apply_patches is idempotent (reverse-check), so the
# per-core sections below re-check harmlessly. Without this, a
# melocafe patch failure only surfaced after ~26 minutes of other
# core builds (runs 144/147), because MeloCafe builds last.
[ -f Frameworks/mupen64.framework/mupen64 ] || apply_patches ThirdParty/Cores/mupen64 mupen64
[ -f Frameworks/swanstation.framework/swanstation ] || apply_patches ThirdParty/Cores/swanstation swanstation
[ -f Frameworks/dolphin.framework/dolphin ] || apply_patches ThirdParty/Cores/dolphin dolphin
if [ "${MIKAN_BUILD_WIIU:-0}" = "1" ] && [ ! -f Frameworks/melocafe.framework/melocafe ]; then
    [ -d ThirdParty/Cores/melocafe ] || {
        echo "melocafe: tree missing; run scripts/fetch-cores.sh with MIKAN_BUILD_WIIU=1" >&2
        exit 1
    }
    apply_patches ThirdParty/Cores/melocafe melocafe
fi

# --- mGBA (GB/GBC/GBA), CMake libretro target ---
if [ ! -f Frameworks/mgba.framework/mgba ]; then
    cmake -S ThirdParty/Cores/mgba -B build-cores/mgba -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
        -DCMAKE_OSX_SYSROOT="$SDK" \
        -DBUILD_LIBRETRO=ON -DSKIP_LIBRARY=ON \
        -DBUILD_QT=OFF -DBUILD_SDL=OFF -DBUILD_GL=OFF -DBUILD_GLES2=OFF \
        -DBUILD_GLES3=OFF -DBUILD_TEST=OFF -DBUILD_SUITE=OFF \
        -DUSE_FFMPEG=OFF -DUSE_ZLIB=ON -DUSE_PNG=OFF -DUSE_SQLITE3=OFF \
        -DUSE_ELF=OFF -DUSE_DISCORD_RPC=OFF
    cmake --build build-cores/mgba --parallel "$JOBS"
    package mgba "$(find build-cores/mgba -name '*_libretro*.dylib' | head -1)"
fi

# --- Mesen (NES), libretro Makefile ---
if [ ! -f Frameworks/mesen.framework/mesen ]; then
    make -C ThirdParty/Cores/mesen/Libretro platform=ios-arm64 -j"$JOBS"
    package mesen "$(find ThirdParty/Cores/mesen/Libretro -name '*_libretro_ios.dylib' | head -1)"
fi

# --- bsnes (SNES), libretro Makefile ---
if [ ! -f Frameworks/bsnes.framework/bsnes ]; then
    make -C ThirdParty/Cores/bsnes platform=ios-arm64 -j"$JOBS"
    package bsnes "$(find ThirdParty/Cores/bsnes -name '*_libretro_ios.dylib' | head -1)"
fi

# --- melonDS DS (DS), CMake, JIT and OpenGL off (software renderer) ---
if [ ! -f Frameworks/melonds.framework/melonds ]; then
    cmake -S ThirdParty/Cores/melonds -B build-cores/melonds -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
        -DCMAKE_OSX_SYSROOT="$SDK" \
        -DENABLE_JIT=OFF -DENABLE_OPENGL=OFF -DENABLE_COMPUTE_RENDERER=OFF \
        -DBUILD_TESTING=OFF
    cmake --build build-cores/melonds --parallel "$JOBS"
    package melonds "$(find build-cores/melonds -name '*_libretro*.dylib' | head -1)"
fi

# --- Mupen64Plus-Next (N64), libretro Makefile ios-arm64 (no dynarec) ---
if [ ! -f Frameworks/mupen64.framework/mupen64 ]; then
    apply_patches ThirdParty/Cores/mupen64 mupen64
    make -C ThirdParty/Cores/mupen64 platform=ios-arm64 HAVE_PARALLEL_RSP=0 HAVE_PARALLEL_RDP=0 -j"$JOBS"
    package mupen64 "$(find ThirdParty/Cores/mupen64 -maxdepth 1 -name '*_libretro_ios.dylib' | head -1)"
fi

# --- SwanStation (PS1), CMake iOS, interpreter only ---
# DISABLE_RECOMPILER (patches/swanstation/0001-no-jit.patch) excludes
# the AArch64 CPU recompiler + vixl at compile time; upstream would
# otherwise build them on Apple arm64 and only default to the
# interpreter at runtime (CI #160 audit caught CPU::Recompiler /
# vixl symbols in the packaged framework). Audited before packaging.
if [ ! -f Frameworks/swanstation.framework/swanstation ]; then
    apply_patches ThirdParty/Cores/swanstation swanstation
    cmake -S ThirdParty/Cores/swanstation -B build-cores/swanstation -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
        -DCMAKE_OSX_SYSROOT="$SDK" \
        -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF \
        -DDISABLE_RECOMPILER=ON
    cmake --build build-cores/swanstation --parallel "$JOBS"
    dylib="$(find build-cores/swanstation -name '*_libretro*.dylib' | head -1)"
    [ -n "$dylib" ] || { echo "swanstation: no libretro dylib produced" >&2; exit 1; }
    jit_syms="$(nm "$dylib" 2>/dev/null | grep -iE 'vixl|CPU10Recompiler|CodeGenerator' | head -n 10 || true)"
    if [ -n "$jit_syms" ]; then
        echo "swanstation: JIT symbols present, refusing to package: $(printf %s "$jit_syms" | tr '\n' ' ' | cut -c1-800)" >&2
        echo "::error::swanstation JIT symbols present: $(printf %s "$jit_syms" | tr '\n' ';' | sed 's/%/%25/g' | cut -c1-900)"
        exit 1
    fi
    package swanstation "$dylib"
fi

# --- PPSSPP (PSP), CMake libretro iOS, IR interpreter at runtime ---
if [ ! -f Frameworks/ppsspp.framework/ppsspp ]; then
    cmake -S ThirdParty/Cores/ppsspp -B build-cores/ppsspp -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE=cmake/Toolchains/ios.cmake \
        -DLIBRETRO=ON -DUSE_DISCORD=OFF -DUNITTEST=OFF
    cmake --build build-cores/ppsspp --parallel "$JOBS"
    package ppsspp "$(find build-cores/ppsspp -name '*_libretro*.dylib' | head -1)"
fi

# --- Dolphin (GC/Wii) EXPERIMENTAL, required ---
# parallel-gx1 static Makefile, ios-arm64 target, GLES hardware
# renderer (HAVE_VULKAN=0 avoids a MoltenVK link dependency; the
# libretro host provides a GLES3 FBO). CachedInterpreter only:
# patches/dolphin/ removes JitArm64 and the binary is audited.
# Failure is fatal so GC/Wii never silently disappear.
if [ ! -f Frameworks/dolphin.framework/dolphin ]; then
    apply_patches ThirdParty/Cores/dolphin dolphin
    make -C ThirdParty/Cores/dolphin platform=ios-arm64 HAVE_VULKAN=0 \
        IOS_MINVER=17.0 -j"$JOBS"
    dylib="$(find ThirdParty/Cores/dolphin -maxdepth 1 -name '*_libretro_ios.dylib' | head -1)"
    [ -n "$dylib" ] || { echo "dolphin: no iOS dylib produced" >&2; exit 1; }
    if nm "$dylib" 2>/dev/null | grep -qiE 'JitArm64|Jit64'; then
        echo "dolphin: JIT symbols present, refusing to package" >&2
        exit 1
    fi
    package dolphin "$dylib"
fi

# --- ARMSX2 (PS2) EXPERIMENTAL, opt-in (MIKAN_BUILD_PS2=1) ---
# Upstream libretro core (pcsx2-libretro, ENABLE_LIBRETRO) built for
# iOS arm64 following upstream's own Apple-embedded recipe
# (.gitlab-ci.yml .core-defs-apple-embedded): static dependencies via
# build-dependencies-embedded.sh, root CMake, USE_VULKAN=OFF (Metal GS
# on Apple; no MoltenVK dylib), deployment target 17.4 (upstream's;
# the app itself targets 17.0, so a packaged core would raise the
# effective floor for PS2 only -- revisit before shipping).
#
# Two gates before anything is packaged, both currently closed, so
# PS2 stays hidden in-app (MKSystemRegistry hides absent frameworks):
#  1. Interpreter-only: upstream is JIT-first (EE/IOP/VU recompilers
#     + vixl + VIF dynarec + SW-GS code generators). Mikan's rule is
#     compile-time exclusion + symbol audit, never a runtime toggle,
#     so packaging requires patches/armsx2/0001-no-jit.patch (removes
#     pcsx2/arm64 recompiler sources and forces interpreter config;
#     see docs/PS2.md for the exact surface) AND a clean audit below.
#  2. Presentation: with USE_VULKAN=OFF and no OpenGL on Apple, the
#     libretro frontend has no HW context to present through and
#     falls back to Null GS (placeholder frame). Packaging requires
#     patches/armsx2/0002-presentation.patch (software-frame or Metal
#     presentation into the libretro host). Shipping the placeholder
#     as a playable PS2 would be a fake core.
# Until both patches exist this section still builds the core (when
# opted in) so CI surfaces upstream breakage early, audits it, and
# then deliberately does not package it. Failure is non-fatal.
if [ "${MIKAN_BUILD_PS2:-0}" = "1" ] && [ ! -f Frameworks/armsx2.framework/armsx2 ] \
        && [ -d ThirdParty/Cores/armsx2 ]; then
    (
        set -e
        apply_patches ThirdParty/Cores/armsx2 armsx2
        cd ThirdParty/Cores/armsx2
        if [ ! -d .deps/include/SDL3 ]; then
            APPLE_PLATFORM=ios APPLE_DEPLOYMENT_TARGET=17.4 \
                ./.github/workflows/scripts/macos/build-dependencies-embedded.sh \
                "$(pwd)/.deps"
        fi
        cd "$ROOT"
        cmake -S ThirdParty/Cores/armsx2 -B build-cores/armsx2 -G Ninja \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_SYSTEM_NAME=iOS \
            -DCMAKE_OSX_ARCHITECTURES=arm64 \
            -DCMAKE_OSX_DEPLOYMENT_TARGET=17.4 \
            -DCMAKE_OSX_SYSROOT="$SDK" \
            -DCMAKE_SYSTEM_PROCESSOR=arm64 \
            -DCMAKE_PREFIX_PATH="$ROOT/ThirdParty/Cores/armsx2/.deps" \
            -DCMAKE_FIND_ROOT_PATH="$ROOT/ThirdParty/Cores/armsx2/.deps" \
            -DCMAKE_MACOSX_BUNDLE=OFF \
            -DENABLE_LIBRETRO=ON \
            -DENABLE_QT_UI=OFF -DENABLE_SDL_FRONTEND=OFF \
            -DENABLE_GSRUNNER=OFF -DENABLE_TESTS=OFF \
            -DENABLE_RECOMPILER_TEST_HOOKS=OFF \
            -DUSE_VULKAN=OFF -DX11_API=OFF -DWAYLAND_API=OFF \
            -DDISABLE_ADVANCE_SIMD=TRUE \
            -DCMAKE_DISABLE_PRECOMPILE_HEADERS=ON
        cmake --build build-cores/armsx2 --target pcsx2-libretro \
            --parallel "$JOBS"
    ) && dylib="$(find build-cores/armsx2 -name 'armsx2_libretro*.dylib' | head -1)" \
        && [ -n "$dylib" ] \
        && if nm "$dylib" 2>/dev/null | grep -qiE 'recCpu|psxRec|CpuMicroVU|microVU|vixl|iR5900|iR3000A|Vif_Dynarec|CodeGenerator'; then
               echo "::warning::ARMSX2 core contains recompiler/JIT symbols (expected until patches/armsx2/0001-no-jit.patch lands); not packaging"
               false
           elif [ ! -e patches/armsx2/0002-presentation.patch ]; then
               echo "::warning::ARMSX2 core built and JIT-audit clean, but no presentation patch (patches/armsx2/0002-presentation.patch); PS2 would show a placeholder frame, not packaging"
               false
           else
               package armsx2 "$dylib"
           fi \
        || echo "::warning::ARMSX2 experimental core not packaged (build failure or gates above); PS2 omitted"
fi

# --- MeloCafe (Wii U), MIKAN_BUILD_WIIU=1 (CI: on push) ---
# Direct Cemu-fork core built as a framework (BUILD_HEADLESS_DYLIB is
# forced on iOS upstream), Metal + Vulkan/MoltenVK renderers, vcpkg
# arm64-ios triplet. Mikan patches (patches/melocafe/) remove the PPC
# recompiler/JIT and fix the iOS CI build (LTO off, vcpkg Release
# only, SDL3 frameworks, host-provided MoltenVK). The produced binary
# is audited for JIT symbols, non-system dylib dependencies, and the
# bridge symbols MKCemu resolves. Failure is FATAL when Wii U is
# enabled, like Dolphin GC/Wii: Wii U must never silently disappear
# from a build that claims to include it. See docs/WIIU.md.
if [ "${MIKAN_BUILD_WIIU:-0}" = "1" ] && [ ! -f Frameworks/melocafe.framework/melocafe ]; then
    [ -d ThirdParty/Cores/melocafe ] || {
        echo "melocafe: tree missing; run scripts/fetch-cores.sh with MIKAN_BUILD_WIIU=1" >&2
        exit 1
    }
    apply_patches ThirdParty/Cores/melocafe melocafe
    # vcpkg: binary-cache the built ports (CI caches this directory)
    # and keep buildtrees/packages/downloads out of the fetched tree,
    # which the CI cores cache carries (they are gigabytes).
    # The downloads directory must exist before configure:
    # bootstrap-vcpkg.sh exits immediately when VCPKG_DOWNLOADS is set
    # but is not a directory, which is what killed runs #150/#152
    # (vcpkg.cmake fatal error, no port logs, then a misleading
    # "Cemu.xcodeproj does not exist" from the build step below).
    mkdir -p "$ROOT/.vcpkg-binary-cache" \
        "$ROOT/build-cores/melocafe-vcpkg/downloads"
    export VCPKG_BINARY_SOURCES="${VCPKG_BINARY_SOURCES:-clear;files,$ROOT/.vcpkg-binary-cache,readwrite}"
    export VCPKG_DOWNLOADS="$ROOT/build-cores/melocafe-vcpkg/downloads"
    # Not a "( set -e ... )" subshell under if: -e is suppressed for
    # commands whose status is tested, so a failed configure used to
    # fall through to cmake --build and bury the real error.
    melocafe_failed=0
    (
        # CMAKE_MACOSX_BUNDLE=OFF: iOS executables default to MACOSX_BUNDLE;
        # dependency tools (ZArchive zarchiveTool) install(TARGETS) without
        # BUNDLE DESTINATION is a configure error (#153). Cemu is an
        # explicit FRAMEWORK target, unaffected.
        # Xcode generator (upstream's iOS path). CODE_SIGNING_ALLOWED=NO
        # is required: a CMake-generated framework target otherwise
        # fails in CI with "Signing for 'Cemu' requires a development
        # team". CONFIGURATION_TYPES=Release matches the Release-only
        # vcpkg triplet (no Debug imported locations are generated).
        cmake -S ThirdParty/Cores/melocafe -B build-cores/melocafe -G Xcode \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_CONFIGURATION_TYPES=Release \
            -DCMAKE_SYSTEM_NAME=iOS \
            -DCMAKE_OSX_ARCHITECTURES=arm64 \
            -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
            -DCMAKE_OSX_SYSROOT="$SDK" \
            -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO \
            -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO \
            -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY="" \
            -DCMAKE_MACOSX_BUNDLE=OFF \
            -DVCPKG_INSTALL_OPTIONS="--x-buildtrees-root=$ROOT/build-cores/melocafe-vcpkg/buildtrees;--x-packages-root=$ROOT/build-cores/melocafe-vcpkg/packages" \
            -DENABLE_APPSTORE=ON -DENABLE_SDL=ON \
            -DENABLE_DISCORD_RPC=OFF -DENABLE_HIDAPI=OFF -DENABLE_LIBUSB=OFF \
            -DENABLE_CUBEB=OFF -DENABLE_WXWIDGETS=OFF
    ) || melocafe_failed=1
    if [ "$melocafe_failed" = 0 ]; then
        cmake --build build-cores/melocafe --config Release \
            --parallel "$JOBS" || melocafe_failed=1
    fi
    if [ "$melocafe_failed" != 0 ]; then
        echo "melocafe: configure/build failed" >&2
        # Bootstrap/manifest failures hide the real error in these
        # logs (the CMake fatal error only names the file); surface
        # their tails as annotations, readable without sign-in.
        for log in build-cores/melocafe/vcpkg-bootstrap.log \
                   build-cores/melocafe/vcpkg-manifest-install.log; do
            [ -f "$log" ] || continue
            echo "--- tail of $log" >&2
            tail -n 30 "$log" >&2
            echo "::error::melocafe $(basename "$log") tail: $(tail -n 6 "$log" | tr '\n' ' ' | sed 's/%/%25/g' | cut -c1-900)"
        done
        # vcpkg port failures hide the real error in per-port logs.
        for log in "$ROOT"/build-cores/melocafe-vcpkg/buildtrees/*/*-err.log \
                   "$ROOT"/build-cores/melocafe-vcpkg/buildtrees/*/*-out.log; do
            [ -f "$log" ] || continue
            echo "--- tail of $log" >&2
            tail -n 30 "$log" >&2
        done
        exit 1
    fi
    dylib="$(find build-cores/melocafe -path '*Cemu.framework/Cemu' -type f | head -1)"
    [ -n "$dylib" ] || { echo "melocafe: no Cemu.framework binary produced" >&2; exit 1; }
    # Strip debug (stab) symbols before auditing/packaging: the Xcode
    # product's stab entries carry source/header paths of every TU
    # that includes PPCRecompiler.h for the no-op stub API, which the
    # nm audit below would match as if JIT code were present (#154:
    # BUILD SUCCEEDED, then the gate tripped with no symbol named).
    # strip -S removes only debug entries; every real (global and
    # local) symbol remains for the audit, and the packaged binary is
    # exactly the audited one.
    strip -S "$dylib"
    jit_syms="$(nm "$dylib" 2>/dev/null | grep -iE 'PPCRecompiler|CemuInitJIT|BackendAArch64|xbyak' | head -n 10 || true)"
    if [ -n "$jit_syms" ]; then
        echo "melocafe: JIT symbols present, refusing to package: $(printf %s "$jit_syms" | tr '\n' ' ' | cut -c1-800)" >&2
        exit 1
    fi
    # Only system libraries may be linked: a macOS Homebrew MoltenVK or
    # a dynamic SDL3 would make the framework unloadable on device.
    bad_deps="$(otool -L "$dylib" | tail -n +2 | awk '{print $1}' \
        | grep -vE '^(/System/Library/|/usr/lib/|@rpath/Cemu\.framework/Cemu$)' || true)"
    if [ -n "$bad_deps" ]; then
        echo "melocafe: non-system dylib dependencies, refusing to package:" >&2
        echo "$bad_deps" >&2
        exit 1
    fi
    for sym in _CemuInitialize _CemuLoadFile _CemuLoadTitle _CemuRun \
               _CemuShutdown _SetInterpreter _offer_donated_memory; do
        nm -gU "$dylib" 2>/dev/null | grep -q " $sym\$" || {
            echo "melocafe: bridge symbol $sym missing, refusing to package" >&2
            exit 1
        }
    done
    package melocafe "$dylib"
fi

ls -lh Frameworks/*/ | head -40
