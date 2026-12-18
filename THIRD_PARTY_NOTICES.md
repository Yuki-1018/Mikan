# Third-party notices

Mikan source code: https://github.com/Yuki-1018/Mikan

The application is distributed under the GNU General Public License
v3.0 or later; the full text is bundled in the app as `LICENSE` and
shown on the Licenses screen together with this file and
`ThirdPartyLicenses.txt` (the license texts of the dependencies
below, collected at build time from the pinned source trees by
`scripts/collect-licenses.sh`).

## Azahar (emulation core)

- Source: https://github.com/azahar-emu/azahar
- Pinned commit: `73a6ea19a970cba077a99fe9deedaef07f264089`
  (fetched at build time by `scripts/fetch-azahar.sh`; not vendored
  in this repository)
- License: GNU General Public License v3.0 or later
- Mikan's modifications to the core are kept as patch files in
  `patches/` and are likewise GPLv3-or-later. Complete corresponding
  source is available from the repository above plus the pinned
  upstream commit.

## Bundled dependencies of the pinned Azahar tree

The following are compiled or linked into this build (Azahar
`externals/`, fetched as submodules of the pinned commit). Their
license texts are collected into `ThirdPartyLicenses.txt` at build
time; where an identifier is not listed here, the collected text is
the authoritative statement.

| Dependency | License |
| --- | --- |
| Boost (serialization, iostreams) | Boost Software License 1.0 |
| Crypto++ | Boost Software License 1.0 |
| dds-ktx | see collected text |
| fmt | MIT |
| inih | BSD 3-Clause |
| MicroProfile (profiling disabled in this build) | see collected text |
| microtar | MIT |
| nihstro | see collected text |
| FAAD2 | GNU General Public License v2.0 or later |
| SoundTouch | GNU Lesser General Public License v2.1 or later |
| Teakra | see collected text |
| Zstandard | BSD 3-Clause |
| ENet | MIT |
| nlohmann/json | MIT |
| LibreSSL | ISC / OpenSSL / SSLeay (per-file; see collected texts) |
| cpp-httplib | MIT |
| lodepng | zlib |
| SPIRV-Headers | MIT |
| SPIRV-Tools | Apache License 2.0 |
| glslang | BSD 3-Clause and others (see collected texts) |
| sirit | see collected text |
| VulkanMemoryAllocator | MIT |
| Vulkan-Headers | Apache License 2.0 |
| xxHash | BSD 2-Clause |

## Downloaded at build time

| Dependency | Source | License |
| --- | --- | --- |
| MoltenVK | downloaded by Azahar's CMake into the build tree | Apache License 2.0 |
| tsl::robin_map v1.4.0 | https://github.com/Tessil/robin-map (CMake FetchContent; used by Azahar's video_core because the dynarmic-bundled copy is excluded with the JIT) | MIT |

## Excluded from this build

Not compiled or linked, by build configuration or by Mikan's patches:
dynarmic, oaknut and xbyak (JIT code generators — Mikan has no JIT),
Catch2 (tests off), SDL2, libusb, Cubeb, OpenAL Soft, Discord RPC,
libretro-common, cpp-jwt (web services off), libyuv and
libadrenotools (Android only), Glad (OpenGL off), gamemode
(non-Apple only).

## Not used

No code or assets from Manic Emu, Folium, Delta, the
RetroArch frontend, ZETA, or Provenance are included. (The libretro
cores below use the libretro API; no RetroArch code is included.) File-format compatibility (e.g.
Manic Emu `.3ds.sav` save archives) is implemented from the format
structure, not by copying their code.

## No Nintendo content

This project contains no ROMs, BIOS/firmware, cryptographic keys, or
Nintendo assets, and does not link to sources for them. Users supply
their own files.

## Libretro cores (non-3DS systems)

- mGBA (Game Boy / Game Boy Color / Game Boy Advance) — MPL-2.0.
  https://github.com/mgba-emu/mgba
  (pinned commit `d1ffd5840ab672d51bdbb772d28f761222cfead9`)
- Mesen (NES) — GPL-3.0. https://github.com/libretro/Mesen
  (pinned commit `db07fcfce64cb09e95b4c61bff39d94c457eeddb`)
- bsnes (SNES) — GPL-3.0. https://github.com/libretro/bsnes-libretro
  (pinned commit `f9344df74b3a6de49996cd4841038443ef595502`)

- MeloCafe (Wii U, experimental, opt-in build only) — MPL-2.0.
  https://github.com/stossy11/MeloCafe
  (pinned commit `37ef752d78127ebd67f2ca1c89db9e2f79fac485`;
  Mikan's interpreter-only modifications are in `patches/melocafe/`.
  Only present in builds made with `MIKAN_BUILD_WIIU=1`.)

- Dolphin (GameCube / Wii) — GPL-2.0-or-later.
  https://github.com/libretro/parallel-gx1
  (pinned commit `694f9c5b1ebc1fc92205cf883da1832a9167ea78`;
  Mikan's interpreter-only modifications are in `patches/dolphin/`.)
- ARMSX2 (PlayStation 2, experimental, opt-in build only) — GPL-3.0.
  https://github.com/ARMSX2/ARMSX2
  (pinned commit `82ebc6e67e0362784e031b786cef1c755de454fb`;
  libretro core, not present in default builds and not packaged
  until Mikan's interpreter-only/presentation patches in
  `patches/armsx2/` exist; see docs/PS2.md. Its static dependencies
  in the opt-in build are built from upstream's pinned recipes.)

Pins are in `scripts/fetch-cores.sh`. Each core ships as a separate
embedded framework; their license texts are collected into
`ThirdPartyLicenses.txt` at build time when the core trees are
present. Corresponding source is available from the repositories
above at the pinned commits, and the build scripts in this
repository (`scripts/fetch-cores.sh`, `scripts/build-cores.sh`)
reproduce the shipped binaries. No JIT code is included in any core.
