#!/bin/sh
# Collect license texts for every third-party dependency this build
# compiles or links, from the pinned Azahar tree fetched at build time
# (ThirdParty/Azahar/externals) plus the MoltenVK download and the
# tsl::robin_map FetchContent tree in the build directory.
#
# Usage: collect-licenses.sh <output-file> [build-dir]
#
# The output is bundled in the app as ThirdPartyLicenses.txt and shown
# on the Licenses screen. A dependency whose license file cannot be
# found is listed under "MISSING" at the end and warned about on
# stderr; it is never silently dropped. THIRD_PARTY_NOTICES.md is the
# human-readable index of the same list.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
OUT=${1:?usage: collect-licenses.sh <output-file> [build-dir]}
BUILD=${2:-"$ROOT/build"}
AZAHAR="$ROOT/ThirdParty/Azahar"
EXT="$AZAHAR/externals"

mkdir -p "$(dirname -- "$OUT")"
TMP="$OUT.tmp"
MISSING=""
: > "$TMP"

{
    echo "Third-party license texts"
    echo "========================="
    echo
    echo "Collected at build time from the pinned Azahar tree"
    echo "(commit 73a6ea19a970cba077a99fe9deedaef07f264089) and the"
    echo "build-time downloads. See THIRD_PARTY_NOTICES.md for the index."
    echo
} >> "$TMP"

# emit <display-name> <dir> [extra-file...]
# Appends every LICENSE*/COPYING*/NOTICE* file found at depth <= 2.
emit() {
    name=$1; dir=$2; shift 2
    found=""
    if [ -d "$dir" ]; then
        found=$(find "$dir" -maxdepth 2 -type f \( \
            -iname 'LICENSE*' -o -iname 'COPYING*' -o -iname 'NOTICE*' \
            \) 2>/dev/null | sort)
    fi
    for extra in "$@"; do
        if [ -f "$extra" ]; then
            found=$(printf '%s\n%s' "$found" "$extra")
        fi
    done
    # Drop empty lines.
    found=$(printf '%s\n' "$found" | grep -v '^$' || true)
    if [ -z "$found" ]; then
        echo "collect-licenses: WARNING no license file found for $name ($dir)" >&2
        MISSING="$MISSING
- $name (looked in $dir)"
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

# Azahar itself (GPLv3-or-later); Mikan's own LICENSE is bundled too.
emit "Azahar (emulation core)" "$AZAHAR"

# Bundled dependencies compiled/linked by this build configuration
# (see THIRD_PARTY_NOTICES.md for licenses and for what is excluded).
emit "Boost (serialization, iostreams)" "$EXT/boost"
emit "Crypto++" "$EXT/cryptopp"
emit "dds-ktx" "$EXT/dds-ktx"
emit "fmt" "$EXT/fmt"
emit "inih" "$EXT/inih"
emit "MicroProfile" "$EXT/microprofile"
emit "microtar" "$EXT/microtar"
emit "nihstro" "$EXT/nihstro"
emit "FAAD2" "$EXT/faad2"
emit "SoundTouch" "$EXT/soundtouch"
emit "Teakra" "$EXT/teakra"
emit "Zstandard" "$EXT/zstd"
emit "ENet" "$EXT/enet"
emit "nlohmann/json" "$EXT/json"
emit "LibreSSL" "$EXT/libressl"
emit "cpp-httplib" "$EXT/httplib"
emit "lodepng" "$EXT/lodepng"
emit "SPIRV-Headers" "$EXT/spirv-headers"
emit "SPIRV-Tools" "$EXT/spirv-tools"
emit "glslang" "$EXT/glslang"
emit "sirit" "$EXT/sirit"
emit "VulkanMemoryAllocator" "$EXT/vma"
emit "Vulkan-Headers" "$EXT/vulkan-headers"
emit "xxHash" "$EXT/xxHash"

# Libretro cores (non-3DS systems), fetched by scripts/fetch-cores.sh.
# Only collected when the trees are present (CI fetches them before
# configure; a 3DS-only local build has no core frameworks either).
for core in mgba mesen bsnes melonds mupen64 swanstation ppsspp dolphin melocafe armsx2; do
    if [ -d "$ROOT/ThirdParty/Cores/$core" ]; then
        emit "libretro core: $core" "$ROOT/ThirdParty/Cores/$core"
    fi
done

# Downloaded at build time into the build tree.
emit "MoltenVK" "$BUILD/externals/MoltenVK"
emit "tsl::robin_map" "$BUILD/_deps/tsl-robin-map-src"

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
