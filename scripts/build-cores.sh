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
    make -C ThirdParty/Cores/mupen64 platform=ios-arm64 HAVE_PARALLEL_RSP=0 HAVE_PARALLEL_RDP=0 -j"$JOBS"
    package mupen64 "$(find ThirdParty/Cores/mupen64 -maxdepth 1 -name '*_libretro_ios.dylib' | head -1)"
fi

# --- SwanStation (PS1), CMake iOS ---
if [ ! -f Frameworks/swanstation.framework/swanstation ]; then
    cmake -S ThirdParty/Cores/swanstation -B build-cores/swanstation -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
        -DCMAKE_OSX_SYSROOT="$SDK" \
        -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
    cmake --build build-cores/swanstation --parallel "$JOBS"
    package swanstation "$(find build-cores/swanstation -name '*_libretro*.dylib' | head -1)"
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

# --- Dolphin (GC/Wii) EXPERIMENTAL, optional ---
# No upstream iOS core build exists. Attempt a generic JIT-less build;
# failure is non-fatal and GC/Wii simply do not appear in the app
# (MKSystemRegistry hides systems whose framework is absent).
if [ ! -f Frameworks/dolphin.framework/dolphin ] && [ -d ThirdParty/Cores/dolphin ]; then
    if cmake -S ThirdParty/Cores/dolphin -B build-cores/dolphin -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=iOS -DIOS=ON \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
        -DCMAKE_OSX_SYSROOT="$SDK" \
        -DLIBRETRO=ON -DENABLE_GENERIC=ON -DENABLE_QT=OFF \
        -DENABLE_VULKAN=OFF -DENABLE_OPENGL=ON -DUSE_DISCORD_PRESENCE=OFF \
        && cmake --build build-cores/dolphin --parallel "$JOBS"; then
        dylib="$(find build-cores/dolphin -name '*_libretro*.dylib' | head -1)"
        [ -n "$dylib" ] && package dolphin "$dylib" || echo "dolphin: no dylib produced"
    else
        echo "::warning::Dolphin experimental core failed to build; GC/Wii omitted"
    fi
fi


# --- MeloCafe (Wii U) EXPERIMENTAL, opt-in (MIKAN_BUILD_WIIU=1) ---
# Direct Cemu-fork core built as a framework (BUILD_HEADLESS_DYLIB is
# forced on iOS upstream), Metal + Vulkan/MoltenVK renderers, vcpkg
# arm64-ios triplet. Mikan patches (patches/melocafe/) remove the PPC
# recompiler/JIT sources; the produced binary is audited for JIT
# symbols and discarded if any are present. Failure is non-fatal:
# Wii U simply does not appear in the app. See docs/WIIU.md for the
# known blockers (vcpkg build time, MoltenVK linkage, memory
# entitlement, RAM-donor app extension not yet ported).
if [ "${MIKAN_BUILD_WIIU:-0}" = "1" ] && [ ! -f Frameworks/melocafe.framework/melocafe ] \
        && [ -d ThirdParty/Cores/melocafe ]; then
    (
        set -e
        cd ThirdParty/Cores/melocafe
        for patch in "$ROOT"/patches/melocafe/*.patch; do
            [ -e "$patch" ] || continue
            if git apply --check "$patch" 2>/dev/null; then
                git apply "$patch"
                echo "melocafe: applied $(basename "$patch")"
            elif git apply --reverse --check "$patch" 2>/dev/null; then
                echo "melocafe: $(basename "$patch") already applied"
            else
                echo "melocafe: patch $(basename "$patch") does not apply" >&2
                exit 1
            fi
        done
    ) && cmake -S ThirdParty/Cores/melocafe -B build-cores/melocafe -G Xcode \
        -DCMAKE_SYSTEM_NAME=iOS \
        -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
        -DCMAKE_OSX_SYSROOT="$SDK" \
        -DENABLE_APPSTORE=ON -DENABLE_SDL=ON \
        -DENABLE_DISCORD_RPC=OFF -DENABLE_HIDAPI=OFF -DENABLE_LIBUSB=OFF \
        && cmake --build build-cores/melocafe --config Release --parallel "$JOBS" \
        && dylib="$(find build-cores/melocafe ThirdParty/Cores/melocafe/bin \
            -path '*Cemu.framework/Cemu' -o -name 'libCemu*.dylib' 2>/dev/null | head -1)" \
        && [ -n "$dylib" ] \
        && ! nm "$dylib" 2>/dev/null | grep -qiE 'PPCRecompiler|CemuInitJIT|BackendAArch64|xbyak' \
        && package melocafe "$dylib" \
        || echo "::warning::MeloCafe experimental core failed to build or failed the JIT audit; Wii U omitted"
fi

ls -lh Frameworks/*/ | head -40
