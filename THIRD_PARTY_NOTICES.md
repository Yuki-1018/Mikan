# Third-party notices

## Azahar (emulation core)

- Source: https://github.com/azahar-emu/azahar (pinned commit, fetched at build
  time by `scripts/fetch-azahar.sh`; not vendored in this repository)
- License: GNU General Public License v3.0 or later
- Mikan's modifications to the core are kept as patch files in `patches/` and
  are likewise GPLv3-or-later. The combined application is distributed under
  GPLv3-or-later; complete corresponding source is available from this
  repository plus the pinned upstream commit.

Azahar's own bundled dependencies (fmt, boost, dynarmic — excluded from App
Store builds, MoltenVK, etc.) retain their respective licenses; see the
upstream repository's `externals/` and license files.

## tsl::robin_map

- Source: https://github.com/Tessil/robin-map (v1.4.0, fetched at build time
  via CMake FetchContent; not vendored in this repository)
- License: MIT
- Used by Azahar's video_core. Upstream normally falls back to the copy
  bundled with dynarmic; Mikan excludes dynarmic, so it is fetched directly.

## Not used

No code or assets from Manic Emu, Folium, Delta, PPSSPP, or RetroArch are
included. File-format compatibility (e.g. Manic Emu `.3ds.sav` save archives)
is implemented from the format structure, not by copying their code.

## No Nintendo content

This project contains no ROMs, BIOS/firmware, cryptographic keys, or Nintendo
assets, and does not link to sources for them. Users supply their own files.

## Libretro cores (non-3DS systems)

- mGBA (Game Boy / Game Boy Color / Game Boy Advance) — MPL-2.0.
  https://github.com/mgba-emu/mgba (pinned commit in scripts/fetch-cores.sh)
- Mesen (NES) — GPL-3.0. https://github.com/libretro/Mesen
- bsnes (SNES) — GPL-3.0. https://github.com/libretro/bsnes-libretro

Each core ships as a separate embedded framework. Corresponding source
is available from the repositories above at the pinned commits, and the
build scripts in this repository (scripts/fetch-cores.sh,
scripts/build-cores.sh) reproduce the shipped binaries. No JIT code is
included in any core.
