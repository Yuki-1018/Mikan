# Third-party notices

Mikan — copyright (c) Yuki Mima and contributors.
Mikan's own source code is licensed under the GNU General Public
License v3.0 or later (GPL-3.0-or-later); the full text is in
`LICENSE`, bundled in the app and shown on the Licenses screen
together with this file and `ThirdPartyLicenses.txt` (license texts
collected at build time from the pinned source trees by
`scripts/collect-licenses.sh`).

## Corresponding source

- Mikan: https://github.com/Yuki-1018/Mikan
  (frontend, bridge, build scripts, and all Mikan patches in
  `patches/`; contact: admin@yuki1018.com)
- Every core below is fetched at build time at the exact pinned
  commit listed, by `scripts/fetch-azahar.sh` /
  `scripts/fetch-cores.sh`, and built by `scripts/build-cores.sh`
  and the top-level `CMakeLists.txt`. The pinned upstream tree plus
  Mikan's patches plus those scripts are the corresponding source
  for the shipped binaries. Cores are not vendored in this
  repository and are never downloaded at runtime.
- Sub-dependencies of a core are pinned by that core's own tree
  (submodules, vcpkg manifest, or CMake download) at the pinned
  commit; they are not re-pinned here. Their license texts are
  collected into `ThirdPartyLicenses.txt` where the collector finds
  them; see `docs/LICENSE_AUDIT.md` for the known limits of that
  collection (nested dependency trees are not fully enumerated).

## Trademarks / no affiliation

Mikan is an independent open-source project. It is not affiliated
with, endorsed by, or sponsored by Nintendo, Sony Interactive
Entertainment, or any other console manufacturer. Console and
system names are used only descriptively, to state which user-
supplied game files the app can run. No ROMs, BIOS/firmware,
cryptographic keys, system files, or manufacturer assets are
bundled, distributed, or linked to; users supply their own files.

## Cores bundled in every build

3DS runs on the Azahar core linked into the app binary. The other
systems run as separate embedded frameworks
(`Frameworks/<core>.framework`), dlopen'ed at runtime, each built
interpreter-only (no JIT code in any core; CI audits the binaries
for JIT symbols).

| System | Core | License | Source (pinned commit) |
| --- | --- | --- | --- |
| Nintendo 3DS | Azahar | GPL-3.0-or-later | https://github.com/azahar-emu/azahar @ `73a6ea19a970cba077a99fe9deedaef07f264089` |
| Game Boy / Color / Advance | mGBA | MPL-2.0 | https://github.com/mgba-emu/mgba @ `d1ffd5840ab672d51bdbb772d28f761222cfead9` |
| NES | Mesen | GPL-3.0 | https://github.com/libretro/Mesen @ `db07fcfce64cb09e95b4c61bff39d94c457eeddb` |
| SNES | bsnes | GPL-3.0 | https://github.com/libretro/bsnes-libretro @ `f9344df74b3a6de49996cd4841038443ef595502` |
| Nintendo DS | melonDS DS | GPL-3.0 | https://github.com/JesseTG/melonds-ds @ `f394adbacb5722ee97c1b37c8064da9a25818310` |
| Nintendo 64 | Mupen64Plus-Next | GPL-2.0-or-later | https://github.com/libretro/mupen64plus-libretro-nx @ `8623e490a8773fcb6c10f424cebbdb0ac44e88ea` |
| PlayStation | SwanStation | GPL-3.0 | https://github.com/libretro/swanstation @ `c79458aa0b1ec2b19705e4d1f2a9971db9b2590e` |
| PlayStation Portable | PPSSPP | GPL-2.0-or-later | https://github.com/hrydgard/ppsspp @ `cff8ff8fc30f6402ce731dc8cd92848865925974` |
| GameCube / Wii (experimental) | Dolphin (parallel-gx1 libretro core) | GPL-2.0-or-later | https://github.com/libretro/parallel-gx1 @ `694f9c5b1ebc1fc92205cf883da1832a9167ea78` |

Mikan's modifications: Azahar `patches/*.patch` (GPL-3.0-or-later),
Dolphin `patches/dolphin/` (GPL-2.0-or-later), Mupen64Plus-Next
`patches/mupen64/` (GPL-2.0-or-later). The other cores above are
built unmodified from their pinned commits.

Notes on specific cores:

- SwanStation is the libretro fork of DuckStation taken from its
  GPL-3.0 era. Current DuckStation releases are under different,
  non-commercial terms and are **not** used.
- Snes9x (non-commercial), Gambatte and FCEUmm (GPL-2.0-only) are
  deliberately not used; they cannot be combined into this
  GPL-3.0-or-later distribution.
- The libretro cores use the libretro API. No RetroArch frontend
  code is included.

## Cores in some builds only

| System | Core | License | Source (pinned commit) | When present |
| --- | --- | --- | --- | --- |
| Wii U (experimental) | MeloCafe (Cemu fork) | MPL-2.0 | https://github.com/stossy11/MeloCafe @ `37ef752d78127ebd67f2ca1c89db9e2f79fac485` | Builds with `MIKAN_BUILD_WIIU=1`. CI enables this on every push to `main`, so CI/IPA builds from `main` include it; a plain local build without the flag does not. Mikan's interpreter-only modifications are in `patches/melocafe/` (MPL-2.0). |
| PlayStation 2 (experimental) | ARMSX2 | GPL-3.0 | https://github.com/ARMSX2/ARMSX2 @ `82ebc6e67e0362784e031b786cef1c755de454fb` | **Not packaged in any current build.** With `MIKAN_BUILD_PS2=1` (set in CI) the core is fetched, built, and audited only; `scripts/build-cores.sh` refuses to package it until interpreter-only and presentation patches exist in `patches/armsx2/` (see `docs/PS2.md`). PS2 is hidden in-app while the framework is absent. |

## Bundled dependencies of the pinned Azahar tree

Compiled or linked into this build (Azahar `externals/`, fetched as
submodules of the pinned commit). License texts are collected into
`ThirdPartyLicenses.txt` at build time; where no identifier is
listed here, the collected text is the authoritative statement.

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

Excluded from this build (not compiled or linked, by build
configuration or by Mikan's patches): dynarmic, oaknut and xbyak
(JIT code generators — Mikan has no JIT), Catch2 (tests off),
SDL2, libusb, Cubeb, OpenAL Soft, Discord RPC, libretro-common,
cpp-jwt (web services off), libyuv and libadrenotools (Android
only), Glad (OpenGL off), gamemode (non-Apple only), FFmpeg,
Qt, scripting, GDB stub, and Azahar's built-in key blob
(`ENABLE_BUILTIN_KEYBLOB=OFF`; keys are user-supplied only).

## Downloaded at build time

| Dependency | Source | License |
| --- | --- | --- |
| MoltenVK | downloaded by the pinned Azahar tree's CMake into the build tree (version fixed by that tree, not re-pinned here); statically linked, also used by the MeloCafe core | Apache License 2.0 |
| tsl::robin_map v1.4.0 | https://github.com/Tessil/robin-map (CMake FetchContent, tag `v1.4.0`; used by Azahar's video_core because the dynarmic-bundled copy is excluded with the JIT) | MIT |

## Sub-dependencies of the other cores

Each core framework statically links its own sub-dependencies from
its pinned tree (for example Mupen64Plus-Next's GLideN64 and
bundled libpng/zlib, PPSSPP's `ext/` libraries and submodules,
Dolphin's `Externals/`, melonDS's and SwanStation's bundled
libraries, and — in Wii U builds — MeloCafe's vcpkg ports such as
SDL3, OpenSSL, glslang and Boost, plus its ZArchive, Dear ImGui,
metal-cpp and Vulkan-Headers submodules). Those components remain
under their own licenses as stated in their trees; the collector
copies the license files it finds at the top of each core tree
into `ThirdPartyLicenses.txt`. A complete per-component inventory
of the nested trees has not yet been verified — see
`docs/LICENSE_AUDIT.md`. This is a known notices gap, not a claim
that the list above is exhaustive for sub-dependencies.

## Not used

No code or assets from Manic Emu, Folium, Delta, the RetroArch
frontend, ZETA, or Provenance are included. File-format
compatibility (e.g. Manic Emu `.3ds.sav` save archives) is
implemented from the observed format structure, not by copying
their code. Cover art and controller skins are user-imported
images only; no third-party skins, artwork, cheat databases, or
game content are bundled.
