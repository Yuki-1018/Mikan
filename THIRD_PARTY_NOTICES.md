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

## Core names / attribution

The core names below (Azahar, mGBA, Mesen, bsnes, melonDS,
Mupen64Plus-Next, SwanStation, PPSSPP, Dolphin, MeloCafe) are used
only to identify which upstream open-source core is bundled for
each system — factual, nominative use. They are not Mikan's brand:
the app is named Mikan, no core name or logo appears in the app
name, icon, subtitle, or store keywords, and no core project
affiliates with, endorses, or supports Mikan. Bug reports about
Mikan go to Mikan, not to the core projects. Neither the GPL nor
the MPL grants trademark rights in a project's name or logo
(MPL-2.0 section 2.3 expressly grants none, except as needed for
its notice requirements), so this identification-plus-attribution
use is the extent of the naming: no logos, no "official",
"powered by" branding, and no implication that a core project
released or approved this build.

Where attribution appears: this file and `ThirdPartyLicenses.txt`
on the in-app Licenses screen (Settings), the core name shown in
each system's settings page, and the credits in the project README
and website. The corresponding source for every core is the pinned
upstream commit in the tables below plus Mikan's patches in
`patches/` and the fetch/build scripts, as stated above.

MPL-2.0 cores (mGBA, MeloCafe): the MPL-covered files remain under
MPL-2.0 (sections 3.1-3.3); their Exhibit A source notices are
preserved in the pinned trees and in Mikan's patches, recipients
are told here and on the Licenses screen how to obtain the source
(the pinned commits above), and the license texts ship in
`ThirdPartyLicenses.txt` (section 3.4). The build fails if a
pinned MPL tree is found to carry an Exhibit B "Incompatible With
Secondary Licenses" notice, because that would remove the
section 3.3 basis for distributing the combination under GPL-3.0
terms (`scripts/collect-licenses.sh`).

GPL cores: copyright and license notices are preserved in the
collected texts, the GPL text ships in the app (`LICENSE`), and
modified cores are identified as modified by Mikan's patches
(Azahar, Dolphin, Mupen64Plus-Next, SwanStation, MeloCafe) rather
than presented as upstream releases.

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
`patches/mupen64/` (GPL-2.0-or-later), SwanStation
`patches/swanstation/` (GPL-3.0, compile-time recompiler exclusion).
The other cores above are built unmodified from their pinned
commits.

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
| MicroProfile (profiling disabled in this build) | Unlicense (public domain; text in `microprofile.h`) |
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

nlohmann/json and cpp-httplib are single headers vendored in the
Azahar tree without a LICENSE file (only a copyright line and MIT
identifier in the header); their MIT texts are vendored under
`licenses/azahar-externals/` and collected only after the build
verifies the header markers still match.

LibreSSL acknowledgments (required by the OpenSSL/SSLeay terms that
apply to the inherited parts of LibreSSL, including in advertising
material that mentions its features): This product includes
software developed by the OpenSSL Project for use in the OpenSSL
Toolkit. (http://www.openssl.org/) This product includes
cryptographic software written by Eric Young (eay@cryptsoft.com).
This product includes software written by Tim Hudson
(tjh@cryptsoft.com).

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
its pinned tree. `scripts/collect-licenses.sh` recurses into the
nested dependency trees (PPSSPP `ext/`, Dolphin `Externals/`,
Mupen64Plus-Next `GLideN64/licenses/`, mGBA `third-party/`, MeloCafe
`dependencies/` submodules and vcpkg package copyrights, melonDS
DS's FetchContent tree and its generated attribution file) and
fails the build if a packaged core's license texts are missing.
The inventory below is what is known from the fetch/build scripts
and upstream attribution files; it is **not** yet a verified
per-translation-unit mapping of everything compiled into each
framework (see `docs/LICENSE_AUDIT.md`). Components present in a
tree but excluded by the build flags are noted as such.

| Core | Known sub-dependencies (license where verified) |
| --- | --- |
| mGBA | inih (BSD 3-Clause), LZMA SDK (public domain), zlib (`USE_ZLIB=ON`); FFmpeg/SQLite/libpng/Discord RPC excluded by build flags |
| Mesen, bsnes | libretro-common components where the libretro port bundles them; per-component inventory unverified |
| melonDS DS | melonDS (GPL-3.0-or-later), libretro-common (MIT), libslirp (BSD), fmt (MIT), GLM, zlib, date (MIT), span-lite, yamc, pntr, FatFs, Teakra, tiny-AES-c (Unlicense), FreeBIOS, Open Sans (SIL OFL 1.1); upstream generates `melondsds-LICENSE.txt` at build time and the collector ships it |
| Mupen64Plus-Next | GLideN64 (GPL-2.0-or-later, incl. Rice/gles2n64 license files), cxd4, bundled libpng/zlib (patched by Mikan); ParaLLEl RSP/RDP excluded (`HAVE_PARALLEL_RSP=0`, `HAVE_PARALLEL_RDP=0`) |
| SwanStation | DuckStation-era bundled libraries in the pinned tree; per-component inventory unverified; CPU recompiler/vixl excluded at compile time by Mikan's patch |
| PPSSPP | `ext/` and submodules incl. SPIRV-Cross, glslang, imgui, libchdr, libdeflate, libkirk, libpng, libzip, lua, pugixml, rapidjson, snappy, zlib, cityhash, gason, basis_universal, cpu_features, naett; FFmpeg and miniupnp are present in the tree — whether they are compiled into the iOS libretro build is unverified; Discord excluded (`USE_DISCORD=OFF`); PSPSDK headers under the BSD notice at the top of PPSSPP's `LICENSE.TXT` |
| Dolphin (parallel-gx1) | `Externals/` bundled libraries in the pinned tree; per-component inventory unverified; Vulkan/MoltenVK not linked (`HAVE_VULKAN=0`) |
| MeloCafe (Wii U builds) | vcpkg ports (incl. SDL3, OpenSSL, glslang, Boost — full port list is the pinned tree's vcpkg manifest; copyrights collected from the vcpkg packages directory), ZArchive, Dear ImGui, metal-cpp, Vulkan-Headers submodules; cubeb fetched but excluded (`ENABLE_CUBEB=OFF`), Discord RPC/HIDAPI/libusb/wxWidgets excluded; MoltenVK provided by the host app |
| ARMSX2 (not packaged) | static dependencies built by upstream's embedded recipe; inventory required before any packaging |

## Not used

No code or assets from Manic Emu, Folium, Delta, the RetroArch
frontend, ZETA, or Provenance are included. File-format
compatibility (e.g. Manic Emu `.3ds.sav` save archives) is
implemented from the observed format structure, not by copying
their code. Cover art and controller skins are user-imported
images only; no third-party skins, artwork, cheat databases, or
game content are bundled. Skin-format compatibility (for example
importing a skin file a user made for another emulator) and
custom-server compatibility (for example a user configuring
Pretendo, Wiimmfi, or another community server) are described, if
at all, only as factual compatibility statements naming the format
or service; Mikan bundles no other project's skins, logos, or
server software, is not affiliated with those projects or
services, and does not claim their support. Pretendo's own terms
state that the only unofficial clients it supports are Cemu and
Azahar, so Mikan must never be described as Pretendo-supported.
