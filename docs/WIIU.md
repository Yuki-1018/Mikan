# Wii U (MeloCafe) and PS2 (ARMSX2) status

Researched and partially integrated 2026-12-18. Honest status first:
**Wii U is wired up but not yet built or device-verified in Mikan.**
CI now builds the core on every push (`MIKAN_BUILD_WIIU=1`, user
approved; `workflow_dispatch` input `build_wiiu` defaults on too),
and a build failure is fatal — the same rule as Dolphin GC/Wii — so
Wii U cannot silently disappear from an IPA that should contain it.
The system only appears in-app if the `melocafe` framework was
actually produced. No fake core claims to run games.

## MeloCafe findings (stossy11/MeloCafe @ 37ef752d78127ebd67f2ca1c89db9e2f79fac485)

- Cemu fork, MPL-2.0 (compatible with Mikan's GPLv3-or-later whole;
  dependencies under their own licenses). iOS-only frontend (SwiftUI)
  over the Cemu core; the core builds as a framework on iOS
  (`BUILD_HEADLESS_DYLIB` forced), CMake + vcpkg (`arm64-ios` triplet,
  overlay triplets in-tree), Xcode generator upstream.
- Renderers: Metal (argument buffers) and Vulkan via MoltenVK, both
  forced on for iOS; OpenGL off. SDL3 for controllers/audio plumbing,
  own iOS audio backend. `ENABLE_APPSTORE=ON` stubs private-API use.
- CPU: cached threaded interpreter with pre-decode cache (v1.1) plus
  an optional AArch64 recompiler (JIT via StikDebug). Interpreter is
  selectable (`SetInterpreter`, multicore/single-core); Mikan forces
  interpreter and patches the recompiler out (below).
- Frontend API (C, exported from the framework): `CemuInitialize`,
  `CemuLoadFile`/`CemuLoadTitle`, `CemuRun`, `CemuShutdown`,
  `CemuUIKit_SetMainView/SetPadView/SetPadTouch/SetVisibleOutputs/
  SetDRCPrimary/UpdateMainWindowSize`, and a GameController bridge
  (`GCControllerBridge_add/remove/setOrder/notifyChanged`, controller
  types 0=GamePad 1=Pro 2=Classic 3=Wiimote, button bits A0 B1 X2 Y3
  L4 R5 ZL6 ZR7 -8 +9 L3 10 R3 11 dpad 16-19). TV and GamePad render
  into separate CAMetalLayer-backed views supplied by the frontend.
- Memory: needs `com.apple.developer.kernel.increased-memory-limit`
  (and extended virtual addressing) for most titles; without it
  jetsam kills the app. Upstream also offloads guest RAM to an
  NSExtension "RAM donor" (iOS 26+, 4 GiB shared region offered via
  `offer_donated_memory`) with file-backed/swap fallbacks. **The RAM
  donor extension is not ported to Mikan yet** — it needs an app
  extension target, which the CMake app build does not have.
- Content: `.wua` (base+update+DLC bundle), `.wud/.wux`, `.rpx`,
  `.wuhb`; user-supplied `keys.txt`; `mlc01` saves/updates/DLC;
  graphic packs (incl. cheat packs) from the user data dir; no save
  states in Cemu. Pretendo is possible in principle (account/network
  settings in-core), not wired in Mikan's UI yet.
- Performance claims (60 fps Mario on iPhone 12 Pro) are unverified
  publicly; light/VC titles ~58 fps have been shown. A14+ recommended
  upstream. Mikan labels Wii U experimental regardless.

## What is integrated in Mikan

- `MKSystem`: Wii U registered as a direct (non-libretro) experimental
  system, extensions wua/wud/wux/rpx/wuhb, hidden unless
  `melocafe.framework` is in the bundle. (`.elf` is not claimed: it
  collides with 3DS homebrew.)
- `Bridge/MKCemu.{h,mm}`: dlopen bridge. Forces interpreter, never
  resolves/calls the JIT entry point, sets up
  `Documents/Systems/wiiu/` (mlc01, graphicPacks, shaderCache, README;
  user places `keys.txt`), loads title (base id via `CemuLoadFile`,
  updates/DLC applied by the core from mlc01/.wua), runs on a
  background thread, forwards GamePad touch, registers a virtual
  GamePad + external Pro controllers through the core bridge.
- `Mikan/MKCemuPlayViewController`: TV + GamePad views (portrait
  stacked, landscape primary + secondary), swap TV/GamePad, GamePad
  touch layout (dpad, ABXY, L/R/ZL/ZR, -/+, two sticks), menu with
  quit and the no-save-states note. Strings in all 11 languages.
- `scripts/fetch-cores.sh` / `build-cores.sh`: pinned fetch + build
  (`MIKAN_BUILD_WIIU=1`; CI enables it on push). Fetch pulls only the
  submodules the core uses (not xbyak_aarch64; vcpkg in full, never
  shallow, so manifest baseline resolution does not unshallow
  mid-configure) and drops upstream's bundled MoltenVK.xcframework.
  Build applies `patches/melocafe/*.patch`, builds with
  `ENABLE_APPSTORE=ON` and code signing disabled (a CMake-generated
  framework otherwise requires a development team in CI), and audits
  the binary for PPCRecompiler/CemuInitJIT/BackendAArch64/xbyak
  symbols, non-system dylib dependencies, and the bridge symbols
  MKCemu resolves; any failure is fatal. vcpkg ports are
  binary-cached in CI (`.vcpkg-binary-cache`, saved even on failure)
  and vcpkg buildtrees/packages/downloads are kept out of the cached
  core tree.
- `patches/melocafe/0001-no-jit.patch`: removes all Espresso
  recompiler sources + AArch64 backend + xbyak from the build
  (including the `xbyak_aarch64` link, which would otherwise fail
  once the subdirectory is gone), forces interpreter in
  LaunchSettings and the scheduler, deletes the JIT entry point,
  and stubs the recompiler API surface as renamed `MikanNoJIT_*`
  no-ops (attempt-enter falls back to the interpreter).
- `patches/melocafe/0002-ios-build.patch`: LTO off (upstream forces
  monolithic LTO; too slow/memory-heavy for CI), vcpkg arm64-ios
  triplet Release-only, explicit Apple frameworks for the statically
  linked SDL3, and MoltenVK from the host app: upstream would
  otherwise `find_library` a macOS Homebrew `libMoltenVK.dylib` into
  the iOS core, and its loader only dlopens bare
  `libMoltenVK.dylib`/`MoltenVK.framework/MoltenVK`. Mikan statically
  links MoltenVK and exports `vkGetInstanceProcAddr`, so the loader
  falls back to `RTLD_DEFAULT` and fetches the remaining global
  Vulkan commands through it.
- CI JIT audit extended with the Wii U patterns.
- Memory entitlements merged into `Resources/Mikan.entitlements`
  (`increased-memory-limit` + `extended-virtual-addressing`, kept as
  reference in `Resources/WiiU.entitlements`). A signed build needs
  both capabilities on the App ID / provisioning profile, like
  iCloud; resign tools that cannot grant them strip them.
- File-backed guest RAM (upstream GuestSwap) in `Bridge/MKCemu.mm`:
  a preallocated 4 GiB `MAP_SHARED` temp-file mapping offered via
  `offer_donated_memory` before `CemuInitialize`, opt-in via the
  `guestSwapEnabled` user default (upstream's key), default off.

## Blockers / not done (in order)

1. **Core build unverified.** The MeloCafe tree was inspected as text
   only in this pass; it has not been compiled in Mikan CI yet. The
   known likely failures are preemptively fixed (xbyak link, code
   signing, LTO, vcpkg shallow/baseline + Debug+Release double
   build + binary cache + cache-key flag separation, 120 min
   timeout on Wii U builds, macOS MoltenVK linkage, SDL3
   frameworks), but compile/link errors from core files referencing
   recompiler internals beyond the stubbed API, or vcpkg port
   failures on the arm64-ios triplet, can only be found by the
   first CI run. Iterate on that log; vcpkg per-port log tails are
   printed on failure.
2. **RAM donor extension not ported.** Upstream's donor is an
   ExtensionKit appex (`MeloCafeMemoryHelper`, deployment target
   iOS 26.0, empty entitlements) bound to a host-specific extension
   point (`com.stossy11.MeloCafe` / `RamDonor`, EnhancedSecurity);
   the app side spawns it repeatedly, takes 256 MiB purgeable
   chunks over XPC shmem, remaps them into a 4 GiB region, and
   offers it via `offer_donated_memory`. Porting is feasible but
   not a drop-in: Mikan's app is a CMake/Ninja build with no app
   extension target, so it needs a Swift ExtensionKit target
   (Xcode project generation or manual appex bundle assembly in
   CI), host identifier changed to Mikan's bundle id, embedding
   under `PlugIns/`, and signing/resign handling (sideload tools
   often strip or reject appexes, and it only helps on iOS 26+).
   Until then: memory entitlement + opt-in file-backed guest RAM
   (above) + upstream's sparse-reservation fallback.
3. **Signed-build capabilities** (see above): Increased Memory
   Limit + Extended Virtual Addressing must be enabled on the App
   ID before a signed/TestFlight build will sign.
4. Device verification: rendering, GamePad touch coordinate space,
   controller bridge, audio, quit/restart (Cemu may not restart
   in-process; the load error covers it), performance on A15.
5. Not wired: graphic-pack/cheat UI (packs work from the folder if
   the core loads them; no in-app picker), Pretendo account UI,
   device gyro motion for the virtual GamePad, external-display TV
   output, per-title settings. Save states do not exist upstream.

## PS2 (ARMSX2) assessment — selected, not yet integrated

Update 2026-12-18 (ZETA/Provenance findings): ZETA (closed source)
ships PS2/GC/Wii/Wii U no-JIT on the App Store and Provenance ships
GC/Wii Dolphin there, while its PS2 core (Play!) is JIT-only
playable. So ARMSX2 is the PS2 core selection for Mikan and a pinned
opt-in fetch (`MIKAN_BUILD_PS2=1`) is wired; embedding it as an
interpreter-only framework is the remaining work. See docs/JITLESS.md.

ARMSX2 (GPL-3.0, PCSX2 ARM64 fork) does have a no-JIT interpreter
fallback (EE ~30.55 ms/frame on their test workload after
improvements; most games too slow without JIT, upstream says so).
Unlike MeloCafe it is not a framework-with-C-API core: it is a full
app (own SwiftUI frontend, SDL, Metal GS renderer with .metal
shaders compiled by Xcode), and its interpreter fallback is a
runtime fallback inside a JIT-first codebase — EE/IOP/VU recompilers
are the project's core. Stripping them to an auditable
interpreter-only framework is a much larger patch surface than
MeloCafe's single PPC recompiler, for a result upstream itself calls
mostly too slow. Decision: do not bundle PS2 now; revisit if an
interpreter-only build option or a libretro-style core appears.
Registering a PS2 system without a core would also collide on
extensions (iso/chd/cue) with PSP/PS1. This matches the earlier
stage-3 note in MULTISYSTEM.md, updated with the ARMSX2 findings.
