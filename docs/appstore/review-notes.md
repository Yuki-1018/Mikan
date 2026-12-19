# Notes for Review (draft)

## Decision required first: bundled homebrew demo

Mikan currently bundles **no game content at all**. A reviewer
opening the app sees an empty library and cannot verify core
functionality without supplying their own game files — the classic
guideline 2.1 (completeness) / 4.2 (minimum functionality) trap for
emulators, and it also leaves screenshots with nothing lawful to
show in gameplay.

**Recommendation: bundle one small homebrew program written by the
developer (or clearly freely licensed),** e.g. the existing
"Mikan Test" homebrew, exercising dual screens, touch, and
camera/mic test screens. Document its license in
`THIRD_PARTY_NOTICES.md`, make it launchable from the library on
first run, and use it for screenshots. Alternatives (worse):
instructions asking the reviewer to import a file we link to
(downloadable-content questions, 4.7/5.2.2), or no demo (rejection
risk). Never send reviewers commercial ROMs, BIOS, or keys, or
links to them.

The notes below assume the demo ships. If it does not, delete the
demo paragraph and accept the risk explicitly.

## Paste-ready text for App Store Connect (English)

```
Mikan is a multi-system retro game console emulator (guideline 4.7).
It uses interpreters only; there is no JIT compilation and no
downloadable code. All emulator cores are bundled in the binary.

No games, BIOS files, firmware, or encryption keys are included in
the app, and the app offers no downloads, no store, no links to
obtain games or keys, and no in-app browser. Users import game
files they legally own and dumped themselves, using the Files app
or the app's Documents folder. Because nothing is offered, hosted,
or shared by the app, there is no catalogue/index of software
(4.7.4), no user-generated-content feed or sharing (1.2), and no
content to filter, report, or age-gate (4.7.1/4.7.5). Support and
abuse contact: https://mikan.yuki1018.com/support

How to test without any external files:
1. Launch Mikan. The library contains "Mikan Test", a homebrew
   program we wrote and bundle for testing (license in the app's
   Licenses screen).
2. Tap it to run. It demonstrates both screens, touch input,
   controller input, and camera/microphone test screens.
3. Pause menu (top corner) shows save states, speed, screenshot,
   and settings.

How importing works (optional to test): Library > + > choose a
game file from Files. Supported formats are listed per system in
Settings. Some systems need system files/keys the user dumps from
their own console; the app explains this in Settings and provides
no way to obtain them.

Camera/microphone: requested only when a running game accesses
them, after a native consent prompt for that session, with an
on-screen indicator while active. Denying permission lets the game
continue without camera/mic. Images/audio are processed on-device
and are not collected. Test with the camera/mic screens in
"Mikan Test".

Network features are user-initiated only: local/online multiplayer
by entering a peer address (Room/netplay), optional online play
through a third-party service the user enables with their own
console system files, and iCloud sync of saves/settings to the
user's own iCloud account. There are no accounts, no analytics, no
ads, and no tracking; the developer operates no servers and
collects no data. Privacy policy:
https://mikan.yuki1018.com/privacy

Intellectual property: original name, icon, and UI. No Nintendo,
Sony, or other console-manufacturer assets are included, and Mikan
is not affiliated with them. Console names appear only as a factual
compatibility list. Mikan is open source (GPLv3-or-later):
https://github.com/Yuki-1018/Mikan

Performance: without JIT, some systems (GameCube, Wii, Wii U,
PlayStation 2) are labelled experimental in-app and may not run at
full speed; this is stated in the app description.
```

## Checklist against guidelines

- 2.3.1(a): new/non-obvious features explained with tap-paths. For
  updates, replace the demo section with the specific changes.
- 4.7: emulator, responsible-for-offered-software statement covered
  by "nothing is offered".
- 4.7.2: emulated software gets emulated hardware only; no native
  API exposure beyond sandboxed files/saves.
- 4.7.3: per-session camera/mic consent (must be true in the build;
  see `privacy.md` gap).
- 2.5.2: no downloadable code/cores; no JIT, no dormant JIT paths,
  no instructions to enable JIT externally.
- 5.2: no bundled IP, no links, nominative names only, disclaimer.
- 3.1: free, no IAP, no external payment/unlock links anywhere in
  app or metadata.
- Demo account: not applicable (no accounts) — say so if ASC asks.
- Contact: support URL live with a real contact method before
  submission (guideline 1.5); review contact info in ASC current.
