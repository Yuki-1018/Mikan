# PS Vita (Vita3K) status

Researched 2026-12-19. Honest status first: **PS Vita is not
registered in the frontend and no core is bundled, because Vita3K
has no JIT-less CPU path and its license is incompatible with
Mikan's GPL-3.0-or-later distribution.** Nothing claims to run
Vita games. This file records the evidence and what would have to
change.

## Evidence

- **License: GPLv2, dictated by dependencies.** Upstream README:
  "Vita3K is licensed under the GPLv2 license. This is largely
  dictated by external dependencies, most notably Unicorn."
  (github.com/Vita3K/Vita3K, checked 2026-12-19, HEAD e2d52cc.)
  GPL-2.0-only code cannot be combined into a GPL-3.0-or-later
  work; Mikan's other cores are GPL-2.0-or-later / GPL-3.0 /
  MPL-2.0 (see LICENSE_AUDIT.md). Shipping Vita3K as a separate
  in-process framework does not cure this — it is still one
  combined program. A separate-process design is not available to
  an App Store iOS app in any useful form.
- **CPU is Dynarmic JIT only.** Vita3K's ARM CPU (quad Cortex-A9)
  runs on Dynarmic; there is no interpreter backend to select.
  Dynarmic itself is a recompiler with an InterpreterFallback
  callback for individual instructions, not an interpreter.
  The libretro Vita3K core exposes "CPU Optimizations (Dynarmic
  JIT)" as an option, but turning it off does not yield a
  supported interpreter path (docs.libretro.com/library/vita3k).
- **iOS ports require JIT, explicitly.** The existing iOS ports
  (Vita3KiOS / Hinoki, GPL-2.0, sideload/TestFlight) state:
  "Vita3K translates game code while it runs, so it needs JIT.
  Without JIT, games won't start" and require StikDebug/StosDebug/
  TrollStore to enable JIT, A12+/iOS 17.4+. That is exactly the
  sideload-JIT model Mikan excludes by design (App Store, no JIT
  code paths at all, compile-time exclusion + CI symbol audit).
- **App Store precedents exist but are closed-source.** Zeta and
  similar all-in-one apps list PS Vita support on the App Store
  with no-JIT claims. Their cores are undisclosed; if they derive
  from Vita3K, the GPLv2 terms above apply to them, and their
  interpreter (if any) is not available to reuse. They prove a
  JIT-less Vita interpreter is possible in principle, not that
  one exists as reusable open source.

## What implementation would require

1. A JIT-less ARMv7 interpreter fast enough for a quad-core
   Cortex-A9 at 333-444 MHz with NEON/VFP, four guest threads,
   and Vita HLE threading semantics. Azahar's FastInterp is the
   closest precedent (cached threaded interpreter for 3DS ARM),
   but it is GPL-3.0-or-later Azahar code targeting a different
   CPU/HLE; porting it into Vita3K collides with the GPLv2-only
   license in both directions. A clean-room interpreter is a
   multi-month project on its own, before GXM->Vulkan/MoltenVK
   rendering, firmware/module HLE, and input.
2. License resolution: upstream relicensing (blocked by Unicorn
   and other GPLv2 dependencies), or a Vita core under a
   compatible license. Neither exists today.
3. Only then the frontend work, which is the easy part and is
   already patterned by PSP/PS1: dual analog sticks, front touch
   + rear touchpad zones, L/R (no L2/R2/L3/R3 on hardware),
   savedata under ux0, DLC/update folders, cheat patches,
   experimental labeling.

## Decision

Blocked, documented, not faked. Revisit if (a) Vita3K or a fork
ships a supported interpreter backend, (b) the license situation
changes, or (c) a compatible-license Vita core appears. Until
then PS Vita stays out of the library rather than appearing as a
non-functional entry.
