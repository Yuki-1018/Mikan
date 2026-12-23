# Mikan multi-system expansion

User directive (2026-12-18): add Wii U, Wii, DS, GBA, GC, GBC, GB, N64,
SNES, NES, PSP, PS2 and PS1 alongside 3DS, with every feature other
emulators charge for available free, per-hardware specifics handled
(DLC/updates, multi-disc, memory cards, controllers, special hardware),
debug features included, latest JIT-less research applied. No fake/stub
cores; accuracy and completeness over speed of delivery.

## Architecture

- 3DS keeps its direct Azahar integration (`Bridge/MKCore.mm`).
- Other systems run through a libretro host (`Bridge/MKLibretro.mm`).
  Each core is fetched at build time at a pinned commit
  (`scripts/fetch-cores.sh`), built as a separate embedded framework
  (`scripts/build-cores.sh` -> `Frameworks/<core>.framework`), and
  dlopen'ed at runtime. Separate frameworks avoid `retro_*` symbol
  collisions between cores and keep each core's license boundary clear.
  Cores are never downloaded at runtime (code signing / App Store 2.5.2).
- JIT is excluded at compile time, never by a runtime toggle: dynarec /
  recompiler sources are not built, and CI audits the app binary and
  every embedded framework for JIT symbols.
- Common frontend services for libretro systems: library import by
  extension, save-RAM persistence, save states, cheats, touch +
  external controllers, per-system directories under
  `Documents/Systems/<system>/` (saves, states, system/BIOS files the
  user supplies; nothing copyrighted is bundled).

## Core selection (license + JIT-less viability, researched 2026-12-18)

| System | Core | License | JIT-less on iPhone SE (A15) | Status |
|---|---|---|---|---|
| GB/GBC/GBA | mGBA | MPL-2.0 | full speed, interpreter only | stage 1 |
| NES | Mesen | GPLv3 | full speed | stage 1 |
| SNES | bsnes | GPLv3 | full speed (balanced) | stage 1 |
| DS | melonDS DS | GPLv3 | full speed native res | stage 2 |
| N64 | Mupen64Plus-Next (cached interpreter) | GPL-2.0-or-later | mostly full speed, GLideN64 low res | stage 2, bundled |
| PS1 | SwanStation (interpreter) | GPLv3 | full speed | stage 2, bundled |
| PSP | PPSSPP (IR interpreter) | GPL-2.0-or-later | near full speed (App Store build proves it) | stage 2, bundled |
| GC/Wii | Dolphin parallel-gx1 (CachedInterpreter, JitArm64 patched out) | GPL-2.0-or-later | ~50% in heavy titles even on flagship; experimental | bundled, required build (see JITLESS.md) |
| PS2 | ARMSX2 libretro core, interpreter fallback | GPL-3.0 | EE 30.55ms/frame, mostly too slow; experimental | registered hidden, opt-in build/audit only; no-jit + presentation patches pending (see PS2.md) |
| Wii U | MeloCafe (Cemu fork), direct core | MPL-2.0 | cached threaded interpreter; experimental | wired; CI builds/packages it on every push to main (`MIKAN_BUILD_WIIU=1`, fatal if missing), plain local builds omit it; device-unverified (see WIIU.md) |
| PS Vita | Vita3K (Dynarmic JIT only) | GPL-2.0-only | no JIT-less path; iOS ports require StikDebug JIT | blocked, not registered (see PSVITA.md) |

License audit, notices gaps, and App Store 4.7 mapping: `docs/LICENSE_AUDIT.md`.
`THIRD_PARTY_NOTICES.md` is the shipped notices file and must stay in sync
with `scripts/fetch-cores.sh` pins.

Rejected on license grounds: Snes9x (non-commercial), DuckStation
(CC BY-NC-ND), Gambatte/FCEUmm (GPL-2.0-only, cannot combine with
GPLv3), Play! (no usable interpreter; crashes without JIT).

Honest performance note: GC/Wii/PS2/Wii U cannot reach full speed
JIT-less on current iPhones. They will be labelled experimental in-app
rather than promised as full-speed. Everything up to PSP/DS/3DS is
realistically full speed with cached/IR interpreters (Azahar
FastInterp, PPSSPP IR interpreter are the proof points).

## Per-hardware specifics to handle

- DS: dual screen layout, touchscreen, microphone, Slot-2, DSi NAND
  (user-supplied), no states in DSi mode.
- PSP: Memory Stick savedata layout, DLC under PSP/GAME, native ini
  cheats (libretro cheat API unsupported by core).
- PS1/PS2/GC: memory cards as files, multi-disc via m3u + disc swap.
- GC/Wii: memory card/GCI, Wii NAND/WAD/DLC (standalone Dolphin
  features beyond libretro subset), Wii Remote IR/shake/Nunchuk/Classic.
- Wii U: keys.txt (user-supplied), WUA (base+update+DLC), mlc01 saves,
  GamePad second screen/touch/gyro, no save states in Cemu.
- N64: Controller Pak/Rumble/Transfer Pak, 64DD IPL (user-supplied).
- NES/SNES/GB: FDS disk swap, special chips, mouse/Super Scope/Zapper,
  GB Camera/sensors where cores expose them.

## Stages

1. libretro host + mGBA + Mesen + bsnes (this change).
2. melonDS DS, Mupen64Plus-Next, SwanStation, PPSSPP. HW-render host
   implemented as OpenGL ES 3 FBO + readback into the Metal presenter
   (SET_HW_RENDER, disk control, rewind ring buffer, per-system touch
   layouts incl. analog sticks, video filters, skin import).
3. Dolphin (GC/Wii) attempted as an optional experimental core: the
   build is non-fatal and GC/Wii only appear in-app if the framework
   was actually produced (MKSystemRegistry hides absent cores), with
   an experimental label in the library. ARMSX2 (PS2) and Cemu
   (Wii U) researched 2026-12-18: no iOS libretro core builds exist,
   EE interpreter alone exceeds the frame budget, Cemu interpreter is
   debug-grade and needs the increased-memory entitlement; neither is
   bundled rather than shipped fake. Update 2026-12-18 (MeloCafe
   research): Wii U is now wired as an opt-in direct core
   (interpreter-only patch, GamePad frontend, hidden unless built);
   PS2/ARMSX2 assessed and still not bundled. See docs/WIIU.md.
   RetroAchievements remains unimplemented. Native online beyond 3DS
   is implemented where the pinned core exposes it (DS WFC DNS, PSP
   PRO adhoc, GC BBA) and documented as core-blocked where it does
   not (Wii DNS, PSP infrastructure, GB link cable); see
   docs/ONLINE.md for the per-system evidence.

## Settings organization

Settings stay aggregated and simple as systems are added (user directive
2026-12-18): one Settings tab, common items at top level, per-system
options only where hardware requires them and nested under that system.
No per-system settings sprawl on the top level; defaults are
max-performance with automatic adaptation, as on the 3DS side.

## Paid features elsewhere -> free here

Manic Premium walls (fast-forward cap, save-state slots, cheat slots,
extra controller players), Delta/Manic cloud sync, RetroAchievements,
controller skins/layout editing, AirPlay/external display, quick
save/load + hold buttons, filters/shaders, landscape library: all free
in Mikan, no slot/count limits. Cheat databases and skins are only
bundled if their license is clear; user input + file import is the
baseline. RetroAchievements Hardcore disables cheats/state-loading by
specification.

## Online: three separate systems (never conflated)

A. Native online via custom servers, only where they really exist:
3DS/Wii U Pretendo (unofficial-build caveat, per-game progress), DS/Wii
WFC replacements (Wiimmfi/WiiLink/AltWFC, custom DNS), PSP adhoc +
PRO adhoc/infrastructure servers (user-editable server list), PS2 DEV9
+ fan servers (DNS presets + custom), GC mostly via B. PS1/N64/SNES/
NES/GB have no native online.
B. Input-sync netplay (RetroArch-style): deterministic core + identical
core/content, input delay/rollback. Implemented as Mikan-to-Mikan
lockstep first (host/join, Player 2 online); compatibility with
RetroArch or other emulators is NOT claimed until measured against
their protocol. GC/Wii would use Dolphin-style lockstep; 3DS/Wii U/
PS2/PSP/DS use A instead.
C. Local multiplayer: multiple external controllers + touch assigned
per player, per-hardware player counts (N64/GC/Wii 4P, multitaps),
plus LAN variants of A/B.

Custom servers are third-party operated; Mikan provides the connection
means only, server addresses stay user-editable, and GC/Wii/PS2/Wii U
online is experimental because JIT-less speed may cause kicks.

## Cheats per system

3DS uses Azahar CheatEngine. Libretro systems use retro_cheat_set with
.cht import, per-game persistence and realtime toggling — but some
cores stub it out (PSP uses native ini/CWCheat), so cheat support is
verified per system before being claimed. Formats: Game Genie, Pro
Action Replay, GameShark, Action Replay, CWCheat, Gecko/AR, pnach.

## Controller layouts and JP/US variants

Touch/external/keyboard mappings are stored per system and per device,
including quick-save and other special actions. JP/US preset swaps
confirm/cancel (circle/cross) and ABXY arrangement per system, with
custom overrides; touch layout linkage is optional.
