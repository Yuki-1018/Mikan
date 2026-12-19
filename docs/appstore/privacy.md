# Privacy — data audit, App Privacy labels, PrivacyInfo

Audit date 2026-12-19, against `main` 88af9d9. Scope: `Mikan/`,
`Bridge/`, `Resources/Info.plist`, `Resources/Mikan.entitlements`,
`Resources/PrivacyInfo.xcprivacy`, `THIRD_PARTY_NOTICES.md`.

## What the app actually does with data

| Data / feature | Behaviour (verified in code) | Leaves device? | Developer access? |
| --- | --- | --- | --- |
| Accounts | None. No sign-in, no user IDs issued by the developer | No | No |
| Analytics / ads / tracking | None. No analytics, ad, crash-reporting, or attribution SDK; no IDFA use | No | No |
| HTTP / update checks / artwork | No `NSURLSession` use, no hard-coded URLs in app code; no cover-art or cheat-database fetching | No | No |
| Game files, keys, BIOS/system files | Imported locally by the user, stored in the app container/Documents, processed on-device | Only if user exports via share sheet | No |
| Saves, save states, settings | Local; optionally synced via iCloud (below) | See iCloud | No |
| iCloud sync (`MKCloudSync`) | CloudDocuments container `iCloud.com.yuki1018.mikan` + `NSUbiquitousKeyValueStore`; syncs saves/states/settings to the user's own iCloud account | Yes, to user's iCloud | No — developer has no access to user containers |
| Camera | Emulated in-game camera (3DS). Frames processed on-device, fed to the emulated software | No (unless the game itself sends it online, e.g. Pretendo) | No |
| Microphone | Emulated in-game mic. Audio processed on-device | Same as camera | No |
| Motion (gyro/accel) | `CMMotionManager` for emulated sensors, on-device | No | No |
| Room multiplayer (3DS) | ENet host/join by address the user enters; username (user-set, default derived from a per-install console ID), room name, IP address, and game traffic go to the host/peers | Yes, to peers user chooses | No |
| Netplay (libretro systems) | Lockstep input exchange, TCP 55435, host/join by address; inputs and IP address to the peer | Yes, to peer user chooses | No |
| Online play (Pretendo) | Only when user enables online LLE with their own system files; game traffic (incl. console-unique data from user's files) to Pretendo's third-party servers | Yes, to third-party service user enables | No |
| Artic setup | LAN transfer of system files from the user's own console at an address the user enters | LAN only | No |
| Screenshots / video recording | Created on-device; shared only via user-initiated share sheet | User-initiated | No |
| Save export | `.3ds.sav` via user-initiated share sheet | User-initiated | No |

## App Privacy label answers (proposed)

**Data Not Collected**, on Apple's definition: "collect" means
transmitting data off the device in a way that lets the developer
(or its third-party partners) access it beyond servicing the request
in real time. Mikan's developer receives nothing: no servers, no
analytics, no accounts. The transmissions above are (a) to the
user's own iCloud account, (b) peer-to-peer to addresses the user
enters, or (c) to a third-party game service the user explicitly
enables with their own console data. None is accessible to the
developer.

- Tracking: **No**. No tracking domains; `NSPrivacyTracking` false.
- Data linked to user / not linked: none declared.

Caveats to confirm at entry time:

1. This reasoning must match the privacy policy text. The policy at
   https://mikan.yuki1018.com/privacy must explicitly describe the
   user-directed transmissions (iCloud, Room/netplay peers,
   Pretendo, Artic) even though the label says Data Not Collected,
   plus: no accounts, no analytics/ads, camera/mic on-device,
   retention/deletion (delete app / iCloud data), and contact.
   Policy URL is required in ASC **and** accessible in-app
   (guideline 5.1.1(i)) — verify the in-app link exists.
2. If any future feature adds a developer server, analytics, crash
   reporting, RetroAchievements accounts, or artwork fetching, the
   label must be redone before that build ships.
3. Pretendo is a third-party service; if Apple asks, the answer is
   that the user enables it with their own system files and the
   developer neither operates it nor receives its data. The support
   page should say Pretendo cannot support Mikan connections
   (already stated on the site's online page).

## PrivacyInfo.xcprivacy audit

Current manifest declares: tracking false, no tracking domains, no
collected data types, required-reason APIs UserDefaults (CA92.1)
and FileTimestamp (C617.1).

Verified API use in app code: `NSUserDefaults` (settings, Room
username), file timestamps via `attributesOfItemAtPath` /
`fileModificationDate` (library, cloud sync). No `systemUptime` /
`mach_absolute_time`, disk-space, or active-keyboard API use found
in `Mikan/`/`Bridge/` — **but** the bundled cores (Azahar, libretro
cores, Dolphin, MeloCafe) are large C/C++ codebases that commonly
call `stat` (file timestamps) and monotonic-clock APIs, and
App Store Connect rejects uploads with undeclared required-reason
use (ITMS-91053). Embedded core frameworks should also be checked
for their own manifests.

Change made with this preparation (low-risk, declare-if-used):

- FileTimestamp: added reason `3B52.1` (timestamps of files the user
  selected) alongside `C617.1` (app container). Mikan opens
  user-picked files in place (`LSSupportsOpeningDocumentsInPlace`)
  and reads their timestamps.
- SystemBootTime: added `35F9.1` (measure elapsed time / timers) —
  expected from core timing code.
- DiskSpace: added `E174.1` (check free space before writing) —
  expected from core/save code paths.

Before submission: archive in Xcode, generate the privacy report,
and remove any declared category the report shows as unused, or add
any it flags. The manifest must describe the signed build, not this
audit. Do not declare ActiveKeyboards unless the report flags it.

## Camera / microphone (guideline 4.7.3, 5.1.1, 2.5.14)

Current state: purpose strings present in Info.plist (Japanese
base; verify all 11 `InfoPlist.strings`). Permission is requested
at every 3DS game start in `Bridge/MKCore.mm` (`startWithBootPath:`
calls `requestRecordPermission` and `requestAccessForMediaType:`
unconditionally), whether or not the game uses camera/mic.

Required before submission:

- Request only when a running game actually accesses camera/mic.
- Native consent UI per game/session before exposing camera/mic to
  emulated software (4.7.3 explicit consent in each instance), with
  deny-and-continue fallback (game runs without camera/mic).
- Clear on-screen indicator while camera/mic is active (2.5.14),
  in addition to the system indicator.
- Purpose strings specific and localized, e.g. EN: "Camera is used
  only when a game you run requests it, as the emulated console's
  camera input. Images are processed on this device and are not
  collected." Same pattern for microphone and local network.
- No permission requests at first launch.
