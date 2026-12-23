# Online play: custom servers and netplay

Status at HEAD 056dd0b plus the online patch. Three separate systems,
never conflated:

A. **Native online via custom servers** (the game talks to a fan-run
   replacement service), only where the pinned core actually exposes
   the setting.
B. **Mikan-to-Mikan lockstep netplay** (input exchange; both devices
   run the same game). Not RetroArch-protocol compatible, not the
   original online services.
C. **Local multiplayer** (3DS Room, multiple controllers).

Nothing copyrighted is bundled for any of this: no firmware, NAND,
IOS, keys, accounts, or server software. Addresses below are either
the pinned core's own published defaults or values the user types in
(Settings > By System > <system> > Online). Custom servers are
third-party operated. **No real-server connection has been verified
on device yet**; the UI says so.

## Per-system verdicts

| System | Native custom server | Lockstep (B) | Evidence |
|---|---|---|---|
| 3DS | Implemented (existing): Pretendo via user system files + Nimbus, Room for local | n/a | `Bridge/MKCore.mm`, Settings 3DS page |
| DS | **Implemented**: networking mode + WFC DNS (Kaeru/AltWFC/Wiimmfi presets + custom IPv4 + don't-override) | Refused (single player) | melonDS DS pin `f394adb`: `melonds_network_mode`, `melonds_firmware_wfc_dns` in `src/libretro/config/definitions/{network,firmware}.hpp`; DNS parser accepts any IPv4 (`config.cpp` ParseIpAddress); `ENABLE_NETWORKING` defaults ON and Mikan's build does not disable it, so indirect/libslirp is compiled in. Direct/pcap mode is not offered (iOS apps cannot capture raw frames). |
| PSP | **Implemented**: WLAN toggle (core-beta, default off), PRO adhoc server (core presets + custom hostname/IP), built-in adhoc server, UPnP, stable generated MAC | Refused (single player) | PPSSPP pin `cff8ff8`: `ppsspp_enable_wlan`, `ppsspp_change_pro_ad_hoc_server_address` (parser copies any string verbatim into `sProAdhocServer`; only literal `IP address` uses per-digit options), `ppsspp_enable_builtin_pro_ad_hoc_server`, `ppsspp_enable_upnp`, `ppsspp_change_mac_address01..12` in `libretro/libretro_core_options.h` + `libretro.cpp`. Infrastructure/PSN has **no** libretro option (grep: no infrastructure/DNS key) — core-blocked, documented in the guide. |
| GC | **Implemented**: Broadband Adapter on/off + BBA DNS (default Schthack 3.18.217.27 + custom IPv4) | Refused (see Wii) | parallel-gx1 pin `694f9c5`: only network-related libretro option is `dolphin_gc_sp1`; value 12 = EthernetBuiltIn (slirp BBA, `EXI/BBA/BuiltIn.cpp` in `Makefile.common`). Its DNS is `MAIN_BBA_BUILTIN_DNS` (`[Core] BBA_BUILTIN_DNS` in Dolphin.ini, default `3.18.217.27`), loaded by `UICommon::Init` and not overridden in `Boot.cpp`, so Mikan writes that one key in the user config under `Documents/Systems/gc/saves/User/Config/`. XLink/TAP modes need host tap devices iOS does not provide — not offered. |
| Wii | **Core-blocked**: no in-app setting; guide explains NAND/Wii Menu DNS path (e.g. Wiimmfi 95.217.77.181), unverified | Refused: Dolphin dual-core default on, Wiimote IR/gyro not exchangeable, JIT-less speed | parallel-gx1 `Options.h`: no network/WFC/DNS option at all (full key list checked); Wii network settings live in the emulated NAND (not bundled). Standalone Dolphin NetPlay is not in the libretro core (grep: no netplay code). Disabling TLS certificate verification (`SSLVerifyCertificates`) was deliberately **not** shipped as a "Wiimmfi toggle": unverified and weakens security. |
| NES/SNES | No native online existed | **Implemented** (existing, stabilized) | Mesen/bsnes interpreter cores, real Player-2 port. |
| N64/PS1 | No native online existed | **Implemented, determinism unverified** (guide says so) | Mupen64Plus-Next cached interpreter / SwanStation interpreter; analog sticks now exchanged (previously local-only = instant desync). |
| GB/GBC/GBA | **Core-blocked**: link cable not exposed | Refused (no Player-2 port) | mGBA libretro core exposes no link-cable play; no internet service existed. Honest status row + guide instead of a fake toggle. |
| Wii U | **Blocked/experimental**: Pretendo account/network not wired in MeloCafe bridge | Refused | `docs/WIIU.md`; status row + guide. |
| PS2 | **Excluded**: core not bundled, DEV9 not wired | Refused | `docs/PS2.md`; status row + guide. |

## Lockstep stabilization (this patch)

Previously host/join was offered for every libretro system except
PS2, exchanged only the joypad mask, had no handshake, no timeouts,
and silently fell back to solo play on failure. Now:

- Offered only for NES/SNES/N64/PS1 (`+netplaySupportedForSystemIdentifier:`,
  enforced in the bridge as well as the menu).
- Packet is joypad mask + both analog sticks (12 bytes); analog is
  routed to the correct port for host/joiner.
- 40-byte handshake before the core loads: magic, protocol version,
  role, system, game size + sampled FNV-1a identity hash. Mismatched
  peers get an error instead of silent desync.
- Host waits up to 60 s with a Cancel button and shows its LAN
  address + port 55435; join has a 10 s connect timeout, remembers
  the last address, and accepts hostnames. Failure is reported;
  solo play restarts only after the user acknowledges.
- Socket receive timeout (5 s): a vanished peer is reported via
  `onError` and play continues single-player instead of freezing.
- During netplay the menu hides save/load states, speed, cheats,
  rewind, disc swap and reset (all local-only desync sources), and
  stored cheats are not applied at netplay start.
- Still true and stated in the guide: same game file and matching
  save data are required; internet play needs TCP 55435 forwarded
  to the host; N64/PS1 determinism is unverified.

## Settings layout

Each non-3DS system page is: info, Online, per-system button
mapping, and (libretro systems) controller skins. The Online
section has real controls where the core supports them (DS/PSP/GC),
otherwise an honest status row, plus an Online Guide everywhere.
All strings exist in all 11 locales (parity checked by
scripts/check-localizations.py: 459 keys × 11).
