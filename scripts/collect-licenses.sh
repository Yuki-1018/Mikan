#!/bin/sh
# Collect license texts for every third-party dependency this build
# compiles or links, from the pinned Azahar tree fetched at build time
# (ThirdParty/Azahar/externals), the pinned core trees
# (ThirdParty/Cores), their nested dependency trees, and the build-time
# downloads (MoltenVK, tsl::robin_map, melonDS FetchContent deps,
# MeloCafe vcpkg packages).
#
# Usage: collect-licenses.sh <output-file> [build-dir]
#
# The output is bundled in the app as ThirdPartyLicenses.txt and shown
# on the Licenses screen. A dependency whose license file cannot be
# found is listed under "MISSING" at the end of the output AND fails
# the build (exit 1, one ::error:: annotation): shipping a binary
# whose notices are incomplete must never be a warning-only event.
# THIRD_PARTY_NOTICES.md is the human-readable index of the same list.
#
# Which cores are required: a core whose framework is packaged
# (Frameworks/<core>.framework exists) or which the build flags say
# will be packaged (MIKAN_BUILD_WIIU=1 -> melocafe) must have its tree
# present with license texts. A core with neither framework nor tree
# is not in this build and is skipped; a tree without a framework
# (e.g. ARMSX2 audit-only) is collected when present but not required.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
OUT=${1:?usage: collect-licenses.sh <output-file> [build-dir]}
BUILD=${2:-"$ROOT/build"}
AZAHAR="$ROOT/ThirdParty/Azahar"
EXT="$AZAHAR/externals"
CORES="$ROOT/ThirdParty/Cores"

mkdir -p "$(dirname -- "$OUT")"
TMP="$OUT.tmp"
MISSING=""
: > "$TMP"

{
    echo "Third-party license texts"
    echo "========================="
    echo
    echo "Collected at build time from the pinned Azahar tree"
    echo "(commit 73a6ea19a970cba077a99fe9deedaef07f264089), the pinned"
    echo "core trees, their nested dependency trees, and the build-time"
    echo "downloads. See THIRD_PARTY_NOTICES.md for the index, the"
    echo "corresponding-source locations, and the trademark notices."
    echo
} >> "$TMP"

note_missing() {
    echo "collect-licenses: ERROR no license file found for $1 ($2)" >&2
    MISSING="$MISSING
- $1 (looked in $2)"
}

# emit_files <display-name> <file-list>
emit_files() {
    name=$1; found=$2
    if [ -z "$found" ]; then
        note_missing "$name" "no matching files"
        return
    fi
    {
        echo
        echo "========================================================================"
        echo "$name"
        echo "========================================================================"
    } >> "$TMP"
    printf '%s\n' "$found" | while IFS= read -r file; do
        {
            echo
            echo "---- $file ----"
            echo
            cat "$file"
            echo
        } >> "$TMP"
    done
}

# find_licenses <dir> <maxdepth>: LICENSE*/COPYING*/NOTICE*/copyright
# files, excluding VCS metadata, test fixtures, and the vcpkg tool
# tree itself (its ports are collected from the packages directory).
find_licenses() {
    [ -d "$1" ] || return 0
    find "$1" -maxdepth "$2" \
        \( -name .git -o -name vcpkg -o -name buildtrees \
           -o -name downloads \) -prune -o \
        -type f \( -iname 'LICENSE*' -o -iname 'COPYING*' \
            -o -iname 'NOTICE*' -o -iname 'copyright' \
            -o -iname '*-LICENSE.txt' -o -iname 'license_*.txt' \) \
        -print 2>/dev/null | sort -u
}

# emit <display-name> <dir> [maxdepth] [extra-file...]
emit() {
    name=$1; dir=$2; depth=${3:-2}; shift 3 2>/dev/null || shift $#
    found=$(find_licenses "$dir" "$depth")
    for extra in "$@"; do
        if [ -f "$extra" ]; then
            found=$(printf '%s\n%s' "$found" "$extra" | grep -v '^$' | sort -u)
        fi
    done
    if [ -z "$found" ]; then
        note_missing "$name" "$dir"
        return
    fi
    emit_files "$name" "$found"
}

# Azahar itself (GPL-3.0-or-later); Mikan's own LICENSE is bundled too.
# misc/licenses carries the per-file GPL variants Azahar references.
emit "Azahar (emulation core)" "$AZAHAR" 3

# Bundled dependencies compiled/linked by this build configuration
# (see THIRD_PARTY_NOTICES.md for licenses and for what is excluded).
# Depth 3 so nested notices (e.g. glslang's bundled components) ship.
for dep in \
    "Boost (serialization, iostreams):boost" \
    "Crypto++:cryptopp" \
    "dds-ktx:dds-ktx" \
    "fmt:fmt" \
    "inih:inih" \
    "microtar:microtar" \
    "nihstro:nihstro" \
    "FAAD2:faad2" \
    "SoundTouch:soundtouch" \
    "Teakra:teakra" \
    "Zstandard:zstd" \
    "ENet:enet" \
    "LibreSSL:libressl" \
    "lodepng:lodepng" \
    "SPIRV-Headers:spirv-headers" \
    "SPIRV-Tools:spirv-tools" \
    "glslang:glslang" \
    "sirit:sirit" \
    "VulkanMemoryAllocator:vma" \
    "Vulkan-Headers:vulkan-headers" \
    "xxHash:xxHash"
do
    emit "${dep%%:*}" "$EXT/${dep##*:}" 3
done

# Three Azahar externals are single headers vendored in-tree with no
# LICENSE file (verified at the pinned Azahar commit): MicroProfile
# carries the full Unlicense text in microprofile.h, while
# nlohmann/json and cpp-httplib carry only a copyright line and an
# MIT identifier. Collect MicroProfile's text from the header itself;
# for the two MIT headers, ship the vendored MIT text under
# licenses/azahar-externals/ only after verifying the header still
# carries the exact copyright/identifier that text belongs to, so an
# upstream relicense fails here instead of shipping stale notices.
if [ -f "$EXT/microprofile/microprofile.h" ] \
        && grep -q 'unlicense\.org' "$EXT/microprofile/microprofile.h"; then
    {
        echo
        echo "========================================================================"
        echo "MicroProfile"
        echo "========================================================================"
        echo
        echo "---- $EXT/microprofile/microprofile.h (license header) ----"
        echo
        sed -n '1,/unlicense\.org/p' "$EXT/microprofile/microprofile.h"
        echo
    } >> "$TMP"
else
    note_missing "MicroProfile" "$EXT/microprofile/microprofile.h (Unlicense header)"
fi

# emit_vendored_mit <name> <header> <copyright-marker> <mit-marker> <vendored>
emit_vendored_mit() {
    if [ -f "$2" ] && grep -Fq "$3" "$2" && grep -Fq "$4" "$2" \
            && [ -f "$5" ]; then
        emit_files "$1" "$5"
    else
        note_missing "$1" "$2 (markers) + $5"
    fi
}
emit_vendored_mit "nlohmann/json" "$EXT/json/json.hpp" \
    'SPDX-FileCopyrightText: 2013-2022 Niels Lohmann' \
    'SPDX-License-Identifier: MIT' \
    "$ROOT/licenses/azahar-externals/nlohmann-json-LICENSE.MIT"
emit_vendored_mit "cpp-httplib" "$EXT/httplib/httplib.h" \
    'Copyright (c) 2023 Yuji Hirose' \
    'MIT License' \
    "$ROOT/licenses/azahar-externals/cpp-httplib-LICENSE"

# MPL-2.0 Exhibit B guard: if a pinned MPL core (mGBA, MeloCafe/Cemu)
# carries the Exhibit B notice in a source header, MPL-2.0 section 3.3
# no longer permits distributing it under GPL-3.0 terms as part of
# this larger work. Match the Exhibit B notice sentence itself, not
# the bare phrase: the MPL license text defines the phrase (section
# 1.5), and mGBA's tools/debian/copyright embeds that full text, which
# is not an Exhibit B notice attached to any source file. License and
# copyright files are excluded as well. Fail the build for human
# review instead of silently changing the legal basis.
check_mpl_exhibit_b() {
    core=$1; dir="$CORES/$core"
    [ -d "$dir" ] || return 0
    hits=$(grep -RIlE --exclude='LICENSE*' --exclude='COPYING*' \
        --exclude='copyright' --exclude='NOTICE*' \
        --exclude-dir=.git --exclude-dir=dependencies \
        'Source Code Form is .{0,3}Incompatible With Secondary Licenses' \
        "$dir" 2>/dev/null \
        | head -n 5 || true)
    if [ -n "$hits" ]; then
        echo "collect-licenses: ERROR MPL Exhibit B notice found in $core:" >&2
        echo "$hits" >&2
        MISSING="$MISSING
- MPL Exhibit B review required for $core (Incompatible With Secondary Licenses notice in: $(printf %s "$hits" | tr '\n' ' '))"
    fi
}
check_mpl_exhibit_b mgba
check_mpl_exhibit_b melocafe

# Libretro/direct cores. Required when packaged (framework present)
# or enabled by build flag; collected whenever the tree is present.
# Depth 6 reaches nested dependency trees (PPSSPP ext/, Dolphin
# Externals/, Mupen64Plus-Next GLideN64/licenses/, mGBA third-party/,
# MeloCafe dependencies/ submodules) without walking all of vcpkg.
for core in mgba mesen bsnes melonds mupen64 swanstation ppsspp \
            dolphin melocafe armsx2; do
    required=0
    [ -f "$ROOT/Frameworks/$core.framework/$core" ] && required=1
    if [ "$core" = melocafe ] && [ "${MIKAN_BUILD_WIIU:-0}" = "1" ]; then
        required=1
    fi
    if [ -d "$CORES/$core" ]; then
        emit "core: $core" "$CORES/$core" 6
    elif [ "$required" = 1 ]; then
        note_missing "core: $core (packaged but tree absent)" "$CORES/$core"
    fi
done

# melonDS DS FetchContent dependencies live in its build tree, not in
# the fetched core tree; upstream also generates a combined
# attribution file there (melondsds-LICENSE.txt). Collect both.
if [ -f "$ROOT/Frameworks/melonds.framework/melonds" ] \
        || [ -d "$ROOT/build-cores/melonds" ]; then
    emit "melonDS DS build-time dependencies" \
        "$ROOT/build-cores/melonds/_deps" 4 \
        "$ROOT/build-cores/melonds/melondsds-LICENSE.txt"
fi

# MeloCafe vcpkg ports: license texts land in
# packages/<port>/share/<port>/copyright in the vcpkg packages root
# that build-cores.sh redirects out of the fetched tree.
if [ "${MIKAN_BUILD_WIIU:-0}" = "1" ] \
        || [ -f "$ROOT/Frameworks/melocafe.framework/melocafe" ]; then
    emit "MeloCafe vcpkg ports" \
        "$ROOT/build-cores/melocafe-vcpkg/packages" 5
fi

# Downloaded at build time into the build tree. Both are linked into
# every build (MoltenVK statically, robin_map header-only), so a
# missing text is a build failure, not a warning.
emit "MoltenVK" "$BUILD/externals/MoltenVK" 3
emit "tsl::robin_map" "$BUILD/_deps/tsl-robin-map-src" 2

if [ -n "$MISSING" ]; then
    {
        echo
        echo "========================================================================"
        echo "MISSING license texts (not found in the fetched trees)"
        echo "========================================================================"
        printf '%s\n' "$MISSING"
    } >> "$TMP"
fi

mv "$TMP" "$OUT"
echo "collect-licenses: wrote $OUT"

if [ -n "$MISSING" ]; then
    # One annotation only: the workflow error-extraction step has a
    # 10-annotation budget and must not be flooded by this gate.
    echo "::error::collect-licenses: missing license texts, refusing to ship incomplete notices:$(printf %s "$MISSING" | tr '\n' ';' | sed 's/%/%25/g' | cut -c1-900)"
    exit 1
fi
