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
