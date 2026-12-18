# JIT-less research and per-architecture interpreter selection

Surveyed 2026-12-18 (user note: JIT-less emulation has moved fast in
the last few weeks). Measured numbers are separated from marketing
claims throughout. Mikan rule stays: no JIT code in the binary
(compile-time exclusion + CI symbol audit), never a runtime toggle.

## What changed recently (evidence)

- **Azahar FastInterp (3DS, ARM)**: cached interpreter; Azahar 2127
  reports >200% speed on iPhone XS-class hardware for many titles.
  This is Mikan's 3DS core already.
- **iCube engine 5 (GC/Wii, PowerPC)**: Dolphin fork rebuilt its
  jitless engine: blocks translated to callback chains, fused
  compare/branch pairs, direct threaded dispatch, tail calls between
  handlers (58 handlers got their own branch), inline cache on block
  links (92% hit rate on Wind Waker), PGO. **Measured** (project's own
  perf doc, strict methodology): Wind Waker intro 0.59-0.61x real
  time, Chibi-Robo ~0.47-0.53x. The circulating "60 fps at 2x"
  claim has no published source from the project and contradicts
  their numbers; treat as unverified. An IR-tier engine 6 was ~1.7x
  slower and abandoned — evidence that a second IR tier does not pay
  off at this scale, direct threaded dispatch does.
- **Dolphin CachedInterpreter (GC/Wii, PowerPC)**: upstream cached
  interpreter; DolphiniOS no-JIT mode measured Mario Kart Wii ~30 fps
  (50%) on iPhone 16 Pro Max with defaults. Provenance ships a Dolphin
  libretro core (GC/Wii) in its App Store build with
  automatic-with-fallback JIT classification; iCube/TestFlight uses
  Cached Interpreter by default.
- **MeloCafe (Wii U, PowerPC)**: cached threaded interpreter +
  pre-decode interpreter cache (v1.1), Metal argument buffers, guest
  RAM offloaded to an NSExtension RAM donor / file-backed memory.
  60 fps Mario claims unverified; light titles ~58 fps shown.
- **ARMSX2 (PS2, MIPS EE/IOP/VU)**: no-JIT interpreter fallback added
  2026; EE time improved 37.55 -> 30.55 ms/frame on their workload
  (frame budget is 16.7 ms, so EE alone exceeds it; upstream: most
  games too slow without JIT). Play! (Provenance's PS2 core) is
  officially only playable with JIT — rejected for Mikan.
- **ZETA (closed source, App Store)**: added PS2/GC/Wii 2026-09-20
  (v3.0.2) and Wii U 2026-10-26 (v3.1.0), marketed no-JIT; reviews
  show Mario Kart Wii full speed and GT4 excellent, NFS slow, on
  iPhone 17 Pro. Closed source: proves App Store viability and that
  flagship hardware helps, but nothing can be reused or audited.
- **iSH (x86)**: threaded-code gadgets measured 3-5x vs a switch
  interpreter — the classic result behind threaded dispatch choices.
- **PPSSPP IR interpreter (PSP, MIPS)**, **SwanStation cached
  interpreter (PS1, MIPS)**, **Mupen64Plus cached interpreter
  (N64, MIPS)**: all already Mikan's selections; App Store PPSSPP
  proves the IR-interpreter approach at near-full speed.

## Technique selection by guest architecture

| Guest | Systems | Chosen approach in Mikan | Why |
|---|---|---|---|
| ARM (GBA/DS/3DS) | mGBA, melonDS DS, Azahar | interpreter / FastInterp cached blocks | Guest/host both ARM-family semantics help; FastInterp block cache + pre-decode is proven >200% on old hardware |
| PowerPC (GC/Wii) | Dolphin parallel-gx1 | CachedInterpreter (block cache), JitArm64 patched out | iCube shows callback-chain/threaded refinements help (~0.5-0.6x measured) but are fork-specific; upstream CachedInterpreter is the auditable, maintained base. Revisit iCube engine if it lands in a reusable core |
| PowerPC (Wii U) | MeloCafe | cached threaded interpreter + pre-decode cache, recompiler patched out | Only iOS Wii U core; threaded dispatch + pre-decode matches iSH/iCube evidence |
| MIPS (PS1/PSP/N64) | SwanStation, PPSSPP, Mupen64Plus-Next | cached / IR interpreter | Proven full/near-full speed JIT-less |
| MIPS (PS2 EE/IOP/VU) | ARMSX2 (not yet bundled) | interpreter fallback only | EE alone 30.55 ms/frame > budget; VU microcode interpretation is the other wall. No threaded/cached EE interpreter exists yet upstream; that is the gap to watch |
| x86 | — | n/a | No x86 system in Mikan; iSH gadget results inform threaded dispatch generally |
| 65xx/Z80/SH etc. | NES/SNES/GB | plain interpreters (Mesen/bsnes/mGBA) | Full speed already; dispatch overhead is not the bottleneck |

Techniques and where they apply:
- **Threaded dispatch / tail calls**: biggest win when decode+dispatch
  dominates (PPC, x86). Present in MeloCafe; iCube's engine 5;
  Dolphin CachedInterpreter is block-cached but not fully threaded.
- **Block cache + inline-cache block links**: amortizes decode,
  skips dispatcher on predictable jumps (iCube 92% hit). Azahar
  FastInterp, Dolphin CachedInterpreter, SwanStation, Mupen.
- **Pre-decode cache**: decode once, store compact form (MeloCafe
  v1.1, FastInterp). Helps icache pressure on big PPC/ARM code.
- **Fused ops** (compare+branch): iCube; worth it where flag-setting
  + branch pairs are idiomatic (PPC, MIPS delay slots are the
  opposite: fusion must respect delay-slot semantics).
- **IR tier**: measured negative (iCube engine 6, 1.7x slower);
  PPSSPP's IR interpreter works because the IR is the JIT's IR reused
  as a threaded interpreter, not an extra translation layer.
- **RAM offload / memory entitlement**: Wii U (MeloCafe donor),
  GC/Wii/Wii U jetsam headroom. Not a CPU technique but gates
  whether the interpreter gets to run at all.
- **Metal argument buffers**: MeloCafe GPU side; reduces driver
  overhead so CPU-bound interpreters are not also GPU-bound.

## GC/Wii in Mikan (this change)

Previously Dolphin was an optional CMake attempt against
libretro/dolphin that could silently fail, so GC/Wii might not
appear at all. Now:
- Core: libretro/parallel-gx1 @ 694f9c5 (static Makefile,
  `make platform=ios-arm64`, GLES hardware renderer, HAVE_VULKAN=0).
- Required build: fetch/build failure fails CI; a CI step verifies
  `dolphin.framework` exists. GC and Wii are separate systems sharing
  the core, both labelled experimental.
- `patches/dolphin/0001-no-jit.patch`: JitArm64 sources removed,
  CachedInterpreter is the only/default CPU core, DSP JIT off by
  default; CI audits JitArm64/Jit64 symbols. Core options set to the
  core's real values (`dolphin_cpu_core=5`, renderer `Hardware`,
  DSP HLE on, DSP JIT off).
- Formats: GC gcm/gcz/rvz/wbfs/ciso/tgc, Wii wbfs/wad/rvz. Plain
  `.iso` is claimed by PSP and `.m3u` by PS1 (extension collisions);
  multi-disc GC via the host disk-swap needs an m3u the library
  currently routes to PS1 — known limitation, rename discs to .gcm
  or use rvz. Memory cards / Wii NAND live under
  `Documents/Systems/gc|saves` and `.../wii/` via the libretro
  save/system directories (core-managed; GCI import is core-side).
- Honest speed: expect roughly half speed in demanding titles on
  current phones (DolphiniOS/iCube measurements), lighter GC titles
  playable. Not full speed, and not claimed as such.
- Verified: CI #141 (4bdea71, 2026-12-18) built all cores including
  `dolphin.framework`, passed the GC/Wii framework check and the JIT
  symbol audit, and produced the unsigned IPA. Device boot, speed,
  memory-card and multi-disc behavior are still unverified.
- Controller layout: every system (3DS, all libretro systems incl.
  GC/Wii, Wii U GamePad; PS2 via the libretro path once bundled)
  supports drag-to-position with per-system, per-orientation saved
  offsets and reset-to-default (play menu + Settings reset-all).

## PS2 in Mikan (this change)

ARMSX2 is the selected core (GPL-3.0, interpreter fallback exists,
Play! rejected as JIT-only). Correction to the earlier assessment:
upstream does ship a libretro core (`pcsx2-libretro/`,
`ENABLE_LIBRETRO`) and an iOS/tvOS embedded build recipe, so
`MKLibretroSession` is the bridge and PS2 is registered in-app,
hidden unless `armsx2.framework` is packaged. Two blockers keep it
unpackaged: no interpreter-only build option (EE/IOP/VU recompilers
+ vixl + SW-GS code generators are unconditional; exclusion patch
not yet written) and no iOS presentation path in the libretro
frontend (Vulkan/GL shared context only; Metal GS has no libretro
present path, so it falls back to Null GS placeholder frames).
Opt-in builds (`MIKAN_BUILD_PS2=1`) compile and audit the core but
do not package it until both patches exist. See docs/PS2.md.
