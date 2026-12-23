# Controller skins

Mikan imports controller skins made for other emulators, by format
compatibility only. No skins are bundled; every skin is a file the
user prepared or downloaded themselves. Import and selection are per
system, under Settings > Controls > Controller Skins, under each
system's settings page, or from the pause menu while playing.
Selecting "Built-in Controls" resets a system to the standard layout.

## Supported formats

### Delta `.deltaskin` and Manic EMU `.manicskin`

A zip containing `info.json` plus PDF/PNG assets, as documented by
the Delta skin guide and Manic's homemade-skin guide (Manic skins use
the Delta base format with `public.aoshuang.game.*` identifiers and
extra function buttons).

Supported:

- Representations per device (`iphone`/`ipad`), display type
  (`standard`/`edgeToEdge`, iPad `splitView`) and orientation
  (`portrait`/`landscape`), with fallback to the other display type,
  orientation, then device when a skin omits one.
- Assets: `resizable` PDF/PNG, or `small`/`medium`/`large` PNGs.
- Items with `inputs`/`frame`/`extendedEdges` (per-item edges merge
  over the representation defaults), combo buttons (multiple inputs),
  d-pad direction dictionaries (3x3 grid, corners press two
  directions, center neutral), thumbsticks with moving knob art and
  analog vectors, and the DS touchscreen item.
- `screens` with `inputFrame`/`outputFrame`, including two DS
  screens placed separately; legacy `gameScreenFrame`.
- `translucent` (alpha follows the controller-opacity setting) and
  `debug` (red item frames).
- Manic per-item `asset.normal`/`asset.selected` press art and
  function buttons that have a Mikan equivalent (`menu`,
  `quickSave`, `quickLoad`, `fastForward` and its 2x/3x/4x hold
  variants, `toggleFastForward`, `slowMotion`, `restart`, `quit`,
  `cheatCodes`, `saveStates`, `skins`, `filters`, `rewind`,
  `swapDisk`).
- Systems: GB, GBC, GBA, NES, SNES, N64, DS (Delta), plus PS1, PSP,
  PS2, GameCube and Wii (Manic identifiers). A Delta GBC skin can be
  selected for both GB and GBC. N64 C-buttons/Z, PlayStation shapes,
  GameCube Z and Wii Remote 1/2/+/- map to the same RetroPad buttons
  as Mikan's built-in layouts.

Not supported (import still succeeds; the import message and the
skin list say how many buttons are affected):

- Function buttons with no Mikan equivalent, e.g. `screenshot`,
  `flex`, `volume`, `reverseScreens`, `toggleAnalog`, `palette`,
  `shake`, `amiibo`, `homeMenu`. They render but do nothing.
- Manic flex layout editing and switch-button spring animations:
  skin frames are used as authored; a switch button behaves as a
  normal momentary button with its selected art while pressed.
- CoreImage `filters` on screens: screens are placed, filters are
  not applied.
- Skins for systems Mikan does not have (Genesis, Dreamcast, ...)
  and for 3DS: the 3DS and Wii U play screens keep their own
  layouts, so those skins are rejected with an explanation instead
  of being imported into a place where they could never apply.

### RetroArch overlays (`.cfg`, optionally zipped with its images)

The overlay specification from the Libretro docs. Overlays carry no
system identifier, so an overlay is assigned to the system it was
imported under (import it again under another system to use it
there too).

Supported: multiple pages with `overlay_next`/`next_target`,
full-screen and `overlayN_rect` placement, `aspect_ratio`,
normalized and pixel coordinates, `radial`/`rect` hitboxes,
per-descriptor art, `movable` analog knobs, `alpha_mod`,
`range_mod`, `reach_*`, `exclusive`/`range_mod_exclusive`,
`saturate_pct`, `analog_left`/`analog_right`, `dpad_area`/
`abxy_area` 8-way areas with direction overrides, pipe-separated
combo binds, `nul` decoration, `overlayN_viewport` screen placement,
and hotkey binds with a Mikan equivalent (`menu_toggle`,
`save_state`, `load_state`, `hold_fast_forward`,
`toggle_fast_forward`, `rewind`, `reset`, `exit_emulator`,
disk swap).

Not supported: `retrok_*` keyboard binds and hotkeys with no
equivalent (counted and reported like above), and decorative border
overlays with no input descriptors. A bare `.cfg` without its images
imports with working hitboxes and no art; a zip missing a referenced
image is rejected as broken. Non-full-screen placement is relative
to the whole play screen rather than the game viewport alone.

### Background image

The previous per-system background image (an image behind the
built-in controls) remains available as a selection next to imported
skins, and existing `skin.png` files keep applying until the user
chooses something else.

## Import safety

Archives are capped (512 entries, 128 MB uncompressed), zip-slip
paths are rejected, asset names cannot escape the skin directory,
and broken skins (invalid JSON, missing images, unknown or
unsupported system, no usable buttons) fail with a message naming
the problem. Re-importing the same skin identifier replaces the old
copy only after the new one validates.

Device verification is pending: parsing and geometry are unit-tested
off-device (`tests/test_skin.c`, `tests/make_skin_fixture.py`), but
rendering and touch feel need a real device with real skins.
