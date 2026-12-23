# License audit (2026-12-19)

Scope: what is actually bundled, verified from `scripts/fetch-azahar.sh`,
`scripts/fetch-cores.sh`, `scripts/build-cores.sh`, `CMakeLists.txt`, and
`.github/workflows/build.yml` at `88af9d9` — not from README claims.
This is an engineering audit, not legal advice. Items marked
**unverified** were not checked against the fetched upstream trees in
this pass (the trees are not vendored and were not present locally);
top-level core licenses below are as recorded in the fetch scripts and
`docs/MULTISYSTEM.md` (researched 2026-12-18) and must be re-confirmed
from each pinned tree's license file before an App Store submission.

## What ships, per build flavor

| Build | Cores packaged |
| --- | --- |
| Any build | Azahar (linked into the app) + mGBA, Mesen, bsnes, melonDS DS, Mupen64Plus-Next, SwanStation, PPSSPP, Dolphin (embedded frameworks) + MoltenVK + tsl::robin_map |
| CI push to `main` (and dispatch with `build_wiiu`) | above + MeloCafe (`MIKAN_BUILD_WIIU=1`, fatal if missing) |
| `MIKAN_BUILD_PS2=1` (hardcoded in CI env; the `build_ps2` dispatch input currently has no effect) | ARMSX2 is fetched/built/audited only, **never packaged** until `patches/armsx2/0001-no-jit.patch` and `0002-presentation.patch` exist and the JIT audit is clean. PS2 stays hidden in-app. |

Dolphin and (in Wii U builds) MeloCafe are required: a fetch/build
failure fails CI rather than silently omitting GC/Wii/Wii U.

## Audit table

| Component | License (as recorded) | Compatible with GPL-3.0-or-later distribution? | Notices / source |
| --- | --- | --- | --- |
| Mikan frontend/bridge/patches | GPL-3.0-or-later | — (the whole) | `LICENSE` + this repo; no per-file headers (statement now in `THIRD_PARTY_NOTICES.md`) |
| Azahar | GPL-3.0-or-later | yes | pinned commit + `patches/*.patch` |
| mGBA | MPL-2.0 | yes, via MPL-2.0 §3.3 secondary-license compatibility, **unless** a file carries an "Incompatible With Secondary Licenses" notice (**unverified** per-file) | pinned commit |
| Mesen, bsnes, melonDS DS, SwanStation | GPL-3.0 | yes | pinned commits. SwanStation must stay on the GPL-era fork; current DuckStation terms are non-commercial and must never be merged in |
| Mupen64Plus-Next, PPSSPP, Dolphin | GPL-2.0-or-later | yes (the "or later" allows GPL-3.0 terms for the combination; GPL-2.0-only would not) | pinned commits; Dolphin/Mupen patches in-repo |
| MeloCafe/Cemu (Wii U builds) | MPL-2.0 | same MPL caveat as mGBA (**unverified** per-file); modifications to MPL files must stay MPL-2.0 — `patches/melocafe/` adds `PPCNoJITStubs.cpp` with no license header (fix in the patch, outside this docs pass) | pinned commit + patches |
| ARMSX2 (not packaged) | GPL-3.0 | yes, once packaged | pinned commit; gates in `docs/PS2.md` |
| Azahar externals (Boost, Crypto++, fmt, FAAD2 GPL-2.0-or-later, SoundTouch LGPL-2.1-or-later, LibreSSL, glslang, SPIRV-Tools/Vulkan-Headers Apache-2.0, etc.) | permissive / GPL-2.0-or-later / LGPL / Apache-2.0 | generally yes under GPL-3.0 (Apache-2.0 is GPL-3.0-compatible, not GPL-2.0). **LibreSSL is the open item:** per-file ISC/OpenSSL/SSLeay terms; the historic OpenSSL/SSLeay advertising clause is GPL-incompatible, so which of those files are actually compiled into the network/TLS path must be checked in the pinned tree (**unverified**) | table in `THIRD_PARTY_NOTICES.md`; texts collected at build time |
| MoltenVK | Apache-2.0 | yes (GPL-3.0) | version fixed by pinned Azahar CMake, not recorded in-repo (**gap**: record the version/commit) |
| tsl::robin_map v1.4.0 | MIT | yes | FetchContent by tag, not commit (**gap**: pin by commit hash) |
| Core sub-dependencies (GLideN64, PPSSPP `ext/`+submodules, Dolphin `Externals/`, melonDS/SwanStation bundled libs, MeloCafe vcpkg ports + ZArchive/imgui/metal-cpp/Vulkan-Headers submodules, ARMSX2 static deps if ever packaged) | mostly permissive/GPL-2.0-or-later as far as known | **unverified** — no per-component inventory exists yet; a single GPL-2.0-only or non-commercial sub-dependency would break the combination. Known-good rejections already applied: Snes9x, DuckStation-current, Gambatte, FCEUmm | **main notices gap**, see below |

## Notices completeness — gaps found

`scripts/collect-licenses.sh` (not changed in this pass; fixes belong
to whoever owns scripts/CMake):

1. It only collects `LICENSE*`/`COPYING*`/`NOTICE*` at depth ≤ 2 of
   each core/Azahar-external tree. Nested sub-dependency licenses
   (PPSSPP `ext/`, Dolphin `Externals/`, MeloCafe vcpkg
   `share/<port>/copyright`, etc.) are missed, so MIT/BSD copyright
   notices for those components may not ship. Fix: recurse into the
   known dependency directories, or generate the inventory from each
   core's build metadata, and fail CI on `MISSING`.
2. `MISSING` license texts only warn; the build still succeeds and
   ships the incomplete `ThirdPartyLicenses.txt`. Fix: fail the
   build (at least in CI) when anything is missing.
3. The CMake custom command depends only on `collect-licenses.sh`
   and `fetch-azahar.sh`, not on `fetch-cores.sh`/`build-cores.sh`,
   so an incremental local build can ship a stale license file after
   a core pin change. CI builds fresh, so this is a local-build risk.
4. A core whose tree is absent is silently skipped by the collector.
   If `Frameworks/` is restored from cache without the trees, the
   binaries ship without their license texts. (CI caches trees and
   frameworks under one key, so the risk is mainly local.)
5. Conversely, MeloCafe/ARMSX2 license texts are collected whenever
   their trees are fetched, even in builds that do not package them.
   Harmless over-inclusion; `THIRD_PARTY_NOTICES.md` now states the
   packaging status explicitly.
6. Before this pass, `THIRD_PARTY_NOTICES.md` omitted melonDS DS,
   Mupen64Plus-Next, SwanStation, and PPSSPP entirely, and described
   MeloCafe as "opt-in only" although CI push builds include it.
   Fixed in this pass. Keep the notices table in sync with
   `scripts/fetch-cores.sh` whenever a pin or core changes.

## Source offer

- In-app Licenses screen shows `THIRD_PARTY_NOTICES.md` + `LICENSE` +
  `ThirdPartyLicenses.txt`; the notices give the repo URL, every
  core's upstream URL and pinned commit, and a contact address.
  Patches and build scripts in-repo make the corresponding source
  reproducible. That is the GPL-3.0 §6 network-server offer in
  substance.
- Gaps: (a) no mapping from a shipped binary version to the exact
  Mikan commit (version is `0.1.0 (1)`, no git SHA embedded or
  tagged) — tag releases or embed the commit before distributing;
  (b) sub-dependency pins live only inside upstream trees (Azahar/
  PPSSPP submodules, MeloCafe vcpkg baseline) and MoltenVK's version
  is not recorded — acceptable while the pinned trees remain
  fetchable, but record them for durability; (c) the App Store
  listing/description must also carry the source URL (metadata is
  outside this repo).
- GPL vs App Store: Apple's Licensed Application EULA/DRM and
  GPL-3.0's no-further-restrictions rule are in theoretical tension
  (VLC was pulled in 2011 after a contributor complaint; Delta and
  Manic EMU distribute GPL/AGPL emulators on the store today). Mikan
  cannot grant an App Store exception for upstream cores. Mitigation
  is exactly the above: full corresponding source, in-app notices,
  no extra restrictions imposed by Mikan itself, and the unsigned
  IPA/sideload path staying available. Residual risk is a
  contributor complaint, not an App Review guideline. **Unverified**
  as a legal matter.

## Copied-code check (Manic / Zeta / Folium / Provenance / Delta / RetroArch)

- Grep of the repo finds those names only in comments/docs about
  compatibility and design references, and in the "not used" notice.
  No foreign copyright headers or SPDX tags in `Mikan/`/`Bridge/`.
- Manic `.3ds.sav` compatibility is implemented from an observed
  export sample (zip layout), documented in `MKSaveArchive.h`; file
  formats are not copyrightable expression in the same way code is,
  but keep the implementation original — do not consult Manic source
  for it. Manic is AGPL-3.0: copying its code would impose AGPL
  terms (including network-use source offer) on Mikan.
- Cover art and skins are user-imported; the only bundled images are
  Mikan's own icons. No cheat database, artwork database, or
  homebrew catalog is bundled or fetched (frontend contains no
  external URLs at all).
- Limit: this is a text/grep audit, not a similarity scan against
  those codebases (**unverified** beyond that).

## Trademark / naming

- App name "Mikan", bundle id `com.yuki1018.mikan`, and icon are
  original; no console/company name in the name. Keep it that way
  for the App Store name/subtitle/keywords (Guideline 2.3.7; PPSSPP
  Gold was rejected partly for a console name in the title).
- In-app system labels use full console names ("Nintendo 3DS",
  "PlayStation Portable", … in `MKSystem.m`) as descriptive category
  names for user-supplied files, with no logos or manufacturer
  imagery. That is nominative use; risk is low but not zero, and
  screenshots will necessarily show those labels — keep screenshots
  to Mikan's own UI plus self-made/homebrew content, no commercial
  game art, box art, or hardware photos (2.3.8/2.3.9/5.2.1).
- README uses system abbreviations and core names descriptively;
  the website already carries a not-affiliated disclaimer (checked
  in the site source, which lives outside this repo). The app itself
  had no disclaimer; `THIRD_PARTY_NOTICES.md` now carries one and is
  shown on the Licenses screen. "Manic-compatible" appears only in
  code comments/docs, not in UI strings — keep it out of marketing
  copy. "GamePad", "HOME Menu", "Friend List" in UI/guide text are
  descriptive references to user-installed system software.

## App Store Guideline 4.7 mapping

Against `research_notes/appstore-emulator-compliance-20261217-0229`
(2026-12-17). Mikan offers **no downloads**: no ROM/BIOS/key links or
store, no homebrew catalog, no in-app browser, cheats/covers/skins by
user file import only, all cores bundled and signed in the binary
(2.5.2). That is narrower than 4.7 allows and is the safest posture.

Open items (owners: App Store prep / code, not this docs pass):

1. **Reviewer testability (2.1/4.2):** no bundled demo/homebrew is in
   the repo. Bundle a self-made, freely licensed demo (document its
   license here) or the empty library risks rejection.
2. **Camera/mic (4.7.3, 2.5.14):** purpose strings exist and are
   localized, but no per-game/per-session native consent before
   exposing camera/mic to emulated software was found — only the iOS
   system prompt. Add explicit consent + indicator + deny-and-continue.
3. **Online features vs 4.7.1/1.2/privacy:** Room netplay, lockstep
   netplay, Pretendo via user-installed Nimbus/system files, Artic
   LAN setup from the user's own 3DS, and iCloud sync mean the app
   does transmit data (to peers/user-chosen servers/Apple), even
   though the developer collects nothing. No Mikan accounts, chat,
   hosting, or UGC distribution were found, so 1.2/4.7.1 filtering/
   report/block duties should not apply — state that in Review
   Notes, publish a support/report contact, and make the privacy
   policy + App Privacy labels describe peer/server/iCloud traffic
   accurately instead of a blanket "nothing leaves the device".
   PNID account creation happens inside emulated system software on
   Pretendo's service, not in Mikan; say so in Review Notes.
4. **Privacy manifest:** `PrivacyInfo.xcprivacy` declares only
   UserDefaults (CA92.1) and FileTimestamp (C617.1). Cores very
   likely also touch SystemBootTime and DiskSpace required-reason
   APIs; reconcile with Xcode's privacy report before submission.
5. **Export compliance:** no `ITSAppUsesNonExemptEncryption` key.
   Bundled Crypto++/LibreSSL implement AES/TLS in the binary, so the
   "only Apple OS encryption" answer is not available; expect the
   standard-algorithm path (French declaration if France is a
   territory) and answer App Store Connect accordingly.
6. **Age rating:** answer for the app as shipped (nothing bundled,
   no browser/UGC/ads); precedent is 4+. `docs/DESIGN.md` previously
   said "set the rating high" — corrected to match the research.
7. **Metadata:** name/subtitle/keywords free of console/company/game
   trademarks; description may list supported systems nominatively
   with the not-affiliated disclaimer and the GPL source URL;
   support + privacy policy URLs live and in-app accessible (5.1.1).
8. **JIT:** compile-time exclusion + CI symbol audit already in
   place; keep dormant JIT paths, debugger entitlements, and any
   JIT-enabling instructions out of the App Store build/metadata
   (2.5.2/2.5.19). Increased-memory/extended-VA entitlements (Wii U)
   need the matching App ID capabilities before signing.

## Remaining risks / next actions

1. Per-component sub-dependency license inventory + collector
   recursion + CI failure on missing texts (scripts owner).
2. LibreSSL compiled-file check; MPL secondary-license notice check
   for mGBA/MeloCafe; license-file confirmation from every pinned
   tree (needs the fetched trees).
3. Record MoltenVK version; pin robin_map by commit; tag/embed the
   Mikan commit per distributed build.
4. Demo content, camera/mic consent, privacy manifest/policy,
   export-compliance answers (App Store prep).
5. Legal review of GPL/App Store, nominative trademark use, and
   decryption/keys questions if the app is to be distributed
   commercially — outside this audit.

---

# Re-audit 2026-12-23 (HEAD `056dd0b`)

Scope: core/console/skin/server naming, dependency inventory,
LibreSSL, and the license collector. Primary sources were checked
on 2026-12-23 (URLs below); the pinned upstream trees were **not**
present locally in this pass either, so anything that needs the
pinned tree or the built binary is marked **unverified** rather
than assumed. This is an engineering audit, not legal advice.
Where this section and the 2026-12-19 text disagree, this section
is current.

## Core names: per-name verdict

Rule applied to every name: factual nominative use to identify the
bundled core is acceptable in the in-app per-system settings row,
the Licenses screen, README, and website credits, with attribution
and a no-affiliation statement. Branding use is not: no core name
or logo in the app name, icon, subtitle, store keywords, or
promotional text, no "official"/"powered by" framing, no logos
anywhere. Neither GPL nor MPL grants trademark rights (MPL-2.0
§2.3 grants none except as needed for §3.4 notices; GPL-3.0 §7(e)
permits licensors to decline trademark grants, and no upstream
here grants one), so identification-plus-attribution is the whole
basis. Current UI already follows this (`MKSettingsViewController`
core-name rows are plain text; store metadata contains no core
names at all — re-verified 2026-12-23 across all 11 locales).

| Name | License (source) | Verdict / conditions |
| --- | --- | --- |
| Azahar | GPL-3.0-or-later; upstream relicensed GPLv2+ → GPLv3+ and told downstreams to update metadata (https://github.com/azahar-emu/azahar , https://github.com/azahar-emu/azahar/releases) | Nominative use OK as above. Extra care: Pretendo supports Azahar as a client, not Mikan — never let "Azahar core" copy imply Pretendo support for Mikan (see below). |
| mGBA | MPL-2.0 (https://mgba.io/faq.html , https://github.com/mgba-emu/mgba ; copyright Jeffrey Pfau, inih BSD-3 + LZMA public domain per upstream README) | Nominative OK. MPL duties: §3.1/3.2 source availability (pinned commit in notices), §3.4 notices preserved, Exhibit A headers stay in source. Exhibit B status **unverified** per-file; collector now fails the build if an Exhibit B notice appears in a source header. |
| Mesen | GPL-3.0-or-later per upstream README text (https://github.com/SourMesen/Mesen ; Mikan pins the libretro port) | Nominative OK. Keep exact capitalization. Per-file headers in the pinned libretro tree **unverified**. |
| bsnes | GPL-3.0 (recorded; no primary name/trademark policy found 2026-12-23) | Nominative OK, exact lowercase. Name policy **unverified** — attribution-only use is the mitigation. |
| melonDS (melonDS DS) | GPL-3.0 (pinned tree LICENSE; upstream attribution template enumerates sub-deps) | Nominative OK. UI says "melonDS", notices say "melonDS DS" (the libretro core's actual name) — keep both accurate, do not imply the standalone melonDS project released this core. |
| Mupen64Plus-Next | Recorded GPL-2.0-or-later, but public sources conflict: libretro docs say GPLv3, Steam core page says GPL 2.0 and lists incorporated projects mupen64plus/GLideN64/cxd4/parallel-rsp/angrylion-rdp-plus (https://store.steampowered.com/app/1227440) | Nominative OK. **License-version risk unverified:** if any compiled component is GPL-2.0-only, combining it in one GPL-3.0-or-later distribution needs the separate-framework/aggregation analysis or removal. Verify per-file headers at the pin before submission; do not repeat "GPL-2.0-or-later" as settled until then. |
| SwanStation | GPL-3.0-era DuckStation fork (recorded) | Nominative OK and important: always "SwanStation", never "DuckStation" — current DuckStation is under non-commercial terms and must not be merged or implied. |
| PPSSPP | GPL-2.0-or-later; upstream itself disclaims Sony affiliation (https://www.ppsspp.dev/) | Nominative OK. The name embeds Sony's PSP mark; keep it factual and out of store identity fields. PSPSDK BSD notice in `LICENSE.TXT` must ship (collector recurses `ext/` and the tree root). |
| Dolphin | GPL-2.0-or-later upstream (relicensed 2015); libretro license list says GPLv2 (https://docs.libretro.com/development/licenses/) | Nominative OK, no logo (a forum post claims the logo is CC0; that is not a trademark policy — do not rely on it). **Unverified:** whether the parallel-gx1 fork base contains GPL-2.0-only files, same analysis as Mupen64Plus-Next. |
| MeloCafe | MPL-2.0 inherited from Cemu, dependencies/files excepted per headers (https://github.com/cemu-project/Cemu README license section; MeloCafe is stossy11's Cemu fork) | Nominative OK in-app/notices only. Highest confusion risk of the list because MeloCafe is also a standalone iOS app: keep it out of store description headlines and marketing entirely (currently absent from metadata), always pair with "(Cemu fork)" on first mention, never imply MeloCafe's developer supports Mikan. MPL duties as mGBA; Mikan's new `PPCNoJITStubs.cpp` now carries the Exhibit A header (patch updated 2026-12-23). |

MPL-2.0 text reference: https://spdx.org/licenses/preview/MPL-2.0.html#licenseText
(§1.5 Exhibit B definition, §2.3 no trademark grant, §3.1–3.4
source/notice duties, §3.3 larger-work/secondary-license terms).

Where attribution must appear (now implemented): in-app Licenses
screen (`THIRD_PARTY_NOTICES.md` + `LICENSE` +
`ThirdPartyLicenses.txt`), per-system settings core-name row,
README credits, website credits, and the store description's
source-URL line. Screenshots must not turn a core/console name
into a headline.

## Console / manufacturer names

- In-app system labels (`MKSystem.m`: "Nintendo 3DS", "Game Boy
  Advance", "PlayStation Portable", …) are descriptive category
  names for user-supplied files, plain text, no logos or hardware
  imagery: nominative use, low but non-zero risk, unchanged.
- Store metadata re-audited 2026-12-23 (`docs/appstore/metadata.md`,
  11 locales): name/subtitle/keywords/promotional text contain no
  console, company, core, or other-app terms (Apple Guideline
  2.3.7 identity-field rule; 5.2.1 protected material —
  https://developer.apple.com/app-store/review/guidelines/ ,
  recheck at submission). Console names appear only in the
  description compatibility list; every locale ends with the
  not-affiliated disclaimer; every description now also carries
  the GPL corresponding-source URL (closing the 2026-12-19 gap (c)).
  Description character counts in that file predate the URL line
  and must be re-validated at entry.
- Website (outside this repo, checked in site source): disclaimer
  present on the home page; core names in credits are nominative.
  Site copy must keep the same identity-field discipline (no
  console/core names in page titles used as branding, no logos).

## Skin compatibility and custom servers: naming guidance

- Skins: user-imported images only; nothing bundled. If Delta (or
  Manic/RetroArch) skin-format import is described, wording is
  factual compatibility only — e.g. "imports .deltaskin files you
  made or obtained" — never "Delta skins" as a feature brand, no
  Delta logo/name in store identity fields, no bundled third-party
  skins, and no copying Delta code/assets (AGPL). Delta's own
  store listing disclaims Nintendo affiliation; Mikan's disclaimer
  must not be weaker. Format facts: `.deltaskin` is a zip with
  `info.json` + images (DeltaCore wiki, moved; mirror checked
  2026-12-23: https://github-wiki-see.page/m/rileytestut/DeltaCore/wiki/Skins).
  Whether Mikan currently parses that format is a code question
  outside this audit; do not advertise compatibility that does not
  exist.
- Custom servers (Pretendo, Wiimmfi, WiiLink, AltWFC, …): name the
  service only to state user-configured compatibility, always as
  an unofficial third-party service, no logos, no "online play
  powered by …", no implication the service endorses or supports
  Mikan. Hard constraint from Pretendo's own terms (checked
  2026-12-23, https://pretendo.network/terms/terms-of-service):
  "The only unofficial clients we support are highly accurate, and
  well understood, emulators such as Cemu and Azahar" and no
  third-party service is endorsed — so Mikan copy must say
  Pretendo does not support Mikan connections (site already does;
  keep it), and account creation is on Pretendo's service, not in
  Mikan. Wiimmfi is a closed-source community replacement; naming
  it nominatively is the limit, no bundled patcher/server code
  without a separate license audit.

## Dependency inventory and collector (fixed 2026-12-23)

`scripts/collect-licenses.sh` now: recurses nested dependency
trees (depth 6 for cores: PPSSPP `ext/`, Dolphin `Externals/`,
GLideN64 licenses, mGBA `third-party/`, MeloCafe `dependencies/`
submodules), collects melonDS DS FetchContent deps + upstream's
generated `melondsds-LICENSE.txt`, collects MeloCafe vcpkg package
copyrights, requires license texts for every packaged core
(framework present or `MIKAN_BUILD_WIIU=1`) and for MoltenVK/
robin_map, runs the MPL Exhibit B guard, and **exits 1 with a
single `::error::` annotation on any MISSING** (annotation budget:
one line). CMake custom-command dependencies now include
fetch-cores/build-cores/notices. CI cores cache now also carries
`build-cores/melonds/_deps`, `melondsds-LICENSE.txt`, and
`build-cores/melocafe-vcpkg/packages`, with the cache key bumped
(`cores2-…`) so a pre-fix cache cannot satisfy a build whose
collector would fail — expect one full core rebuild on the first
run after this change. Verified locally against a synthetic
fixture (nested license collected; packaged-core-without-tree and
missing vcpkg copyrights fail with exit 1); **not** yet verified
against the real pinned trees in CI.

Inventory status: `THIRD_PARTY_NOTICES.md` now has a per-core
sub-dependency table from the fetch/build scripts and upstream
attribution files (mGBA inih/LZMA/zlib; melonDS DS list incl.
libslirp/FatFs/Teakra/FreeBIOS/Open Sans OFL; Mupen64Plus-Next
GLideN64/cxd4/libpng/zlib with ParaLLEl excluded; PPSSPP `ext/`
list; MeloCafe vcpkg/submodules with cubeb excluded). Still
**unverified**: Mesen/bsnes/SwanStation/Dolphin per-component
lists, whether PPSSPP's FFmpeg/miniupnp are compiled into the iOS
libretro build, the full MeloCafe vcpkg port list at the pin, and
any per-translation-unit mapping. A single GPL-2.0-only or
non-commercial sub-dependency in a compiled component would still
break the combination; the collector shipping its license text
does not by itself prove compatibility.

## LibreSSL

Claim retained: compiled in. Evidence chain: Azahar's
`.gitmodules` carries `externals/libressl` →
`azahar-emu/ext-libressl-portable`; Mikan forces `ENABLE_ROOM=ON`
and links Azahar's `network` target; `docs/appstore/
export-compliance.md` already asserts LibreSSL TLS/crypto is
compiled in. **Not directly verified** in this pass against the
pinned tree or a built binary (neither was present), so the claim
rests on that chain — confirm from the CI build tree (link map /
`nm` for `SSL_`/`tls_` symbols) before submission, or remove the
claim everywhere (notices, export compliance, privacy) if it is
not actually linked.
License risk stands: LibreSSL is per-file ISC/public-domain for
new code, but inherited OpenSSL/SSLeay code keeps those licenses,
including advertising-acknowledgment clauses (COPYING text:
https://www.boqpod.ch/licenses/libressl-4.2.1-LICENSE.txt ;
per-file mixture confirmed by upstream issue
https://github.com/libressl/openbsd/issues/123). The required
acknowledgments are now in `THIRD_PARTY_NOTICES.md`. No GPL
OpenSSL-exception was found for Azahar/Mikan; if OpenSSL/SSLeay-
licensed files are linked into the GPL-3.0-or-later combination,
that is the classic GPL/OpenSSL incompatibility and needs either
a per-file check showing only ISC/public-domain files are
compiled, an exception from the relevant copyright holders, or
replacing the TLS path. Do not describe this as resolved.

## Remaining risks (honest list)

1. Pinned-tree verification still owed: per-file license headers
   (MPL Exhibit B, Mupen64Plus-Next/Dolphin GPL-2.0-only files,
   SwanStation/bsnes/Mesen sub-deps), LibreSSL compiled-file set,
   PPSSPP FFmpeg/miniupnp, MeloCafe vcpkg port list, MoltenVK
   version recording, robin_map pin-by-commit.
2. Collector behavior against real trees in CI (first `cores2-`
   cache run): recursion may surface license files that reveal
   incompatible components, or miss components whose licenses live
   outside the searched depths/names; either outcome needs review,
   not a workaround that silences the gate.
3. GPL/App Store tension and nominative-trademark risk are
   mitigated, not eliminated; a contributor or trademark-owner
   complaint remains possible. Legal review before commercial
   distribution is still recommended.
4. Store metadata: re-validate description lengths after the
   source-URL line; re-verify system list against the signed
   build; keep core/console/service names out of identity fields
   in every locale and in screenshots.
5. Source-offer durability: tag/embed the Mikan commit per
   distributed build (still open from 2026-12-19).
