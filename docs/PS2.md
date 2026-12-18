# PS2 (ARMSX2) status

Researched and partially integrated 2026-12-18 against the pinned
ARMSX2 commit `82ebc6e67e0362784e031b786cef1c755de454fb` (GPL-3.0,
PCSX2 ARM64 fork). Honest status first: **PS2 is registered in the
frontend and hidden, because no interpreter-only, presentable core
can be packaged yet.** Nothing claims to run PS2 games. The build is
opt-in (`MIKAN_BUILD_PS2=1`, CI `build_ps2`) and non-fatal, like Wii U.

## What upstream actually is (pinned tree, inspected as text)

- A full multi-platform emulator, not just an iOS app: shared core
  (`pcsx2/`, `common/`, `3rdparty/`), Qt/SDL frontends, an iOS app
  (`platforms/ios/`, SwiftUI + a ~7,500-line ObjC bridge over SDL3,
  Metal GS), **and a libretro core** (`pcsx2-libretro/Main.cpp`,
  `ENABLE_LIBRETRO`, output `armsx2_libretro`). That libretro core is
  why Mikan reuses `MKLibretroSession` instead of writing a direct
  bridge: boot, frame pacing, audio, DualShock 2 input (2 ports,
  multitap option), save states (`retro_serialize`, 68 MiB bound),
  disk control (`.m3u` multi-disc), core options v2, and `.pnach`
  cheats are already implemented upstream. `retro_cheat_set` is a
  no-op; rewind and RetroArch cheats are reported unsupported.
- iOS libretro build recipe exists upstream (`.gitlab-ci.yml`
  `.core-defs-apple-embedded`, `allow_failure` "discovery" jobs):
  root CMake with `CMAKE_SYSTEM_NAME=iOS`, static dependencies from
  `.github/workflows/scripts/macos/build-dependencies-embedded.sh`
  (freetype/SDL3/zstd/lz4/libpng/libjpeg-turbo/libwebp/plutovg/
  plutosvg), `USE_VULKAN=OFF`, deployment target 17.4. The iOS app
  build (`platforms/ios/scripts/build-ios-core.sh`,
  `ARMSX2_CORE_ONLY`, target `armsx2_core_libs`) is a separate path
  that forces `USE_OPENGL=OFF`/`USE_VULKAN=OFF` and renders with the
  Metal GS; it does not build the libretro frontend.
- Interpreter fallback is real: `VMManager::UpdateCPUImplementations`
  selects `intCpu`/`psxInt`/`CpuIntVU0/1` when recompilers are off or
  executable memory is unavailable
  (`ClampRuntimeConfigToAvailableCPUProviders` also disables fastmem
  and MTVU). Measured upstream: EE ~30.55 ms/frame on their workload
  (budget 16.7 ms) — most games too slow without JIT, upstream says
  so. PS2 stays labelled experimental regardless.

## The two blockers (why nothing is packaged)

1. **No interpreter-only build option.** The ARM64 recompilers are
   the project's core: `pcsx2/CMakeLists.txt` unconditionally adds
   `pcsx2arm64Sources` (EE `iR5900*`, IOP `iR3000A*`, `microVU*`,
   `recVTLB`, `Vif_Dynarec`, `AsmHelpers`, `RecStubs`, VU AOT) and
   links `vixl` on ARM64. The software GS also runtime-generates
   code (`GSDrawScanlineCodeGenerator.arm64`,
   `GSSetupPrimCodeGenerator.arm64`). Mikan's rule is compile-time
   exclusion + CI symbol audit, never a runtime toggle, so this
   needs `patches/armsx2/0001-no-jit.patch`:
   - drop the recompiler source list (keep `Vif_UnpackNEON`,
     interpreters, `Interpreter.cpp`, `R3000AInterpreter.cpp`,
     VU interpreters) and the `vixl` link;
   - provide the referenced globals (`recCpu`, `psxRec`,
     `CpuMicroVU0/1`) as interpreter-backed providers or remove the
     references in `VMManager.cpp`/`R5900.h`/`R3000A.h`/`VUmicro.h`
     (renamed `MikanNoJIT_*` no-ops like the MeloCafe patch are only
     acceptable where they provably fall back to the interpreter);
   - force `EmuConfig.Cpu.Recompiler.EnableEE/IOP/VU0/VU1`,
     `EnableFastmem`, MTVU off in config load, and remove the
     corresponding settings UI surface in-core;
   - replace or disable the SW-GS code generators (interpreted
     scanline path) — or do not ship the SW renderer (see below);
   - audit: `recCpu|psxRec|CpuMicroVU|microVU|vixl|iR5900|iR3000A|
     Vif_Dynarec|CodeGenerator` must be absent (wired in
     `build-cores.sh` and the CI JIT audit).
   This patch was **not** written in this pass: it is a large,
   compile-iterated change and this environment cannot build iOS
   targets. Writing it blind would be a stub-grade patch.
2. **No presentation path on iOS.** The libretro frontend presents
   through a shared HW context: Vulkan (context negotiation +
   `set_image`) or OpenGL/GLES. On Apple, OpenGL is not offered and
   the embedded recipe sets `USE_VULKAN=OFF` (MoltenVK is a dylib;
   the GS is Metal). With neither, `retro_load_game` finds no HW
   context candidate, forces Null GS, and `retro_run` emits a
   placeholder frame — a black screen with audio. The Metal GS
   (`GSDeviceMTL`) exists in-core but `pcsx2-libretro/Main.cpp` has
   no Metal present path and `Host::GetTopLevelWindowInfo` returns a
   surfaceless window. Packaging that as playable PS2 would be fake.
   `patches/armsx2/0002-presentation.patch` must add one of:
   - **Software presentation (preferred first step):** keep
     `GSRendererType::SW`, read the merged frame back on the GS
     thread, hand XRGB8888 buffers to `video_cb` (the host already
     presents software frames; core option `armsx2_renderer=Software`
     is already set by the frontend). Needs the SW code-generator
     question in (1) answered, and costs CPU on top of an already
     over-budget EE interpreter.
   - **Metal presentation:** render into a `CAMetalLayer`/texture
     the host supplies. The libretro API has no Metal HW-render
     type, so this means a Mikan-specific side channel (extra
     exported symbols the host dlsyms, like the MeloCafe bridge) —
     more work, but the only path to hardware-GS speed.
   - **Vulkan via MoltenVK:** host-side context negotiation in
     `MKLibretroSession` (shared `VkInstance`/`VkDevice`, `set_image`
     handoff) plus a statically linked MoltenVK in the core
     framework. Largest surface; revisit only if upstream's iOS
     libretro jobs stop being `allow_failure`.

`scripts/build-cores.sh` encodes both gates: opted-in builds compile
the core via the upstream embedded recipe and audit it, but package
`armsx2.framework` only when both patches exist and the audit is
clean. Until then PS2 does not appear in-app.

## What is integrated in Mikan (frontend, no core required)

- `MKSystem`: `ps2` registered as experimental libretro system
  (`armsx2` framework), hidden unless the framework is in the
  bundle. Extensions are the non-colliding subset of the core's list
  (`zso bin img mdf nrg dump irx`); `iso`/`cso` route to PSP,
  `chd`/`m3u` to PS1, `elf` to 3DS, `ciso` to GC. Multi-disc works
  in-core via disk control, but `.m3u` playlists route to PS1 today
  (known limitation, same class as GC `.iso`).
- `Bridge/MKLibretro.mm`: real core options (`armsx2_renderer=
  Software`, `armsx2_upscale=1x`, fast boot on, cheats on,
  `armsx2_vu1_thread=off`, EE cycle rate 100%; the previous
  speculative `pcsx2_*` keys were wrong and are gone),
  `GET_CORE_OPTIONS_VERSION` answered (2), and the per-system layout
  created up front: `Documents/Systems/ps2/system/pcsx2/`
  (`bios/`, `resources/`, `memcards/`, `cheats/`, `inis/` + README).
  The core roots everything under `<system dir>/pcsx2/`, so memory
  cards (`Mcd001.ps2`/`Mcd002.ps2`, core-managed), BIOS (user dump,
  required), resources (`GameIndex.yaml` + shaders, required unless
  `ARMSX2_EMBED_RESOURCES` embeds them — default on for libretro),
  and `.pnach` cheats all land there. Save states use the existing
  host slots; save-RAM persistence is inert (core reports no
  `RETRO_MEMORY_SAVE_RAM`, memory cards are files).
- Play screen: DualShock 2 layout already existed (shapes, dual
  sticks, L1/L2/R1/R2, per-system drag-to-position); added touch
  L3/R3 and external-controller stick clicks. Cheats menu explains
  the `.pnach` path instead of showing a `.cht` UI the core ignores.
  Rewind and lockstep netplay are not offered for PS2 (upstream
  rewind unsupported, 68 MiB states; native online is DEV9, not
  wired). Disc-swap menu appears when the core reports >1 disc.
- `scripts/fetch-cores.sh` / `build-cores.sh`: pinned opt-in fetch,
  embedded-recipe build, JIT audit, packaging gates (above),
  non-fatal. License collection includes the armsx2 tree when
  fetched; `THIRD_PARTY_NOTICES.md` updated.

## Not done / next steps (in order)

1. Run CI with `build_ps2=true`; fix whatever the upstream embedded
   recipe breaks against the pinned tree (it is `allow_failure`
   upstream, so expect friction: dependency script time, root-CMake
   iOS configure, SDL3 static link, MetalFX weak-link).
2. Write `patches/armsx2/0001-no-jit.patch` with compile iteration
   in CI; audit must go clean.
3. Write `patches/armsx2/0002-presentation.patch` (software first).
4. Only then: package, device-verify boot/BIOS/memcard/disc-swap/
   states/input/audio, measure speed on A15, decide the 17.4 vs
   17.0 deployment-target question, and update README/site claims.
5. Later: `.iso`/`.chd`/`.m3u` system disambiguation on import,
   DEV9 online, multitap UI (core option exists), rumble
   (`GET_RUMBLE_INTERFACE` currently refused), EyeToy camera
   (refused), per-game settings.
