#!/usr/bin/env python3
"""Synthetic skin fixtures for Mikan's cross-app skin import.

Creates self-made test skins (no third-party art or code) in /tmp and
validates the schema expectations of Mikan/MKSkin.m's parsers:

  /tmp/mikan-skin-fixture/test-gba.deltaskin   Delta GBA, portrait+landscape
  /tmp/mikan-skin-fixture/test-ds.deltaskin    Delta DS, dual screens+touch
  /tmp/mikan-skin-fixture/test-ps1.manicskin   Manic PS1, per-item art
  /tmp/mikan-skin-fixture/test-overlay.zip     RetroArch overlay cfg+PNGs
  /tmp/mikan-skin-fixture/broken.deltaskin     missing asset (must reject)

Usage: python3 tests/make_skin_fixture.py [output-dir]
Exits non-zero if a fixture does not match the documented format.
"""
import json
import struct
import sys
import zipfile
import zlib
from pathlib import Path


def png(width, height, rgba=(40, 40, 40, 255)):
    """Minimal valid RGBA PNG, solid color (self-made test art)."""
    def chunk(tag, data):
        body = tag + data
        return struct.pack(">I", len(data)) + body + struct.pack(
            ">I", zlib.crc32(body) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    raw = b"".join(b"\x00" + bytes(rgba) * width for _ in range(height))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
            + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))


def frame(x, y, w, h):
    return {"x": x, "y": y, "width": w, "height": h}


def delta_gba():
    portrait = {
        "assets": {"resizable": "portrait.png"},
        "mappingSize": {"width": 414, "height": 896},
        "extendedEdges": {"top": 10, "bottom": 10, "left": 10, "right": 10},
        "items": [
            {"inputs": {"up": "up", "down": "down",
                        "left": "left", "right": "right"},
             "frame": frame(24, 560, 140, 140)},
            {"inputs": ["a"], "frame": frame(330, 580, 60, 60),
             "extendedEdges": {"top": 0, "bottom": 0, "left": 0, "right": 24}},
            {"inputs": ["b"], "frame": frame(252, 640, 60, 60)},
            {"inputs": ["l"], "frame": frame(16, 470, 80, 40)},
            {"inputs": ["r"], "frame": frame(318, 470, 80, 40)},
            {"inputs": ["select"], "frame": frame(120, 790, 70, 30)},
            {"inputs": ["start"], "frame": frame(224, 790, 70, 30)},
            {"inputs": ["menu"], "frame": frame(182, 840, 50, 30)},
            {"inputs": ["a", "b", "start", "select"],
             "frame": frame(182, 740, 50, 30)},
            {"inputs": ["quickSave"], "frame": frame(16, 840, 60, 30)},
            {"inputs": ["fastForward"], "frame": frame(338, 840, 60, 30)},
        ],
        "screens": [{"inputFrame": frame(0, 0, 240, 160),
                     "outputFrame": frame(27, 120, 360, 240)}],
        "translucent": False,
    }
    landscape = {
        "assets": {"small": "landscape_small.png",
                   "medium": "landscape_medium.png",
                   "large": "landscape_large.png"},
        "mappingSize": {"width": 896, "height": 414},
        "items": [
            {"inputs": {"up": "up", "down": "down",
                        "left": "left", "right": "right"},
             "frame": frame(40, 220, 140, 140)},
            {"inputs": ["a"], "frame": frame(800, 240, 60, 60)},
            {"inputs": ["b"], "frame": frame(720, 300, 60, 60)},
            {"inputs": ["menu"], "frame": frame(423, 360, 50, 30)},
        ],
        "screens": [{"outputFrame": frame(248, 27, 400, 267)}],
        "translucent": True,
    }
    info = {
        "name": "Mikan Test GBA",
        "identifier": "com.yuki1018.mikan.test.gba",
        "gameTypeIdentifier": "com.rileytestut.delta.game.gba",
        "debug": False,
        "representations": {"iphone": {"edgeToEdge": {
            "portrait": portrait, "landscape": landscape}}},
    }
    files = {"info.json": json.dumps(info).encode(),
             "portrait.png": png(414, 896),
             "landscape_small.png": png(448, 207),
             "landscape_medium.png": png(896, 414),
             "landscape_large.png": png(1344, 621)}
    return info, files


def delta_ds():
    portrait = {
        "assets": {"resizable": "ds_portrait.png"},
        "mappingSize": {"width": 414, "height": 896},
        "items": [
            {"inputs": {"up": "up", "down": "down",
                        "left": "left", "right": "right"},
             "frame": frame(24, 640, 120, 120)},
            {"inputs": ["a"], "frame": frame(340, 680, 52, 52)},
            {"inputs": ["b"], "frame": frame(340, 740, 52, 52)},
            {"inputs": ["x"], "frame": frame(340, 620, 52, 52)},
            {"inputs": ["y"], "frame": frame(282, 680, 52, 52)},
            {"inputs": ["menu"], "frame": frame(182, 840, 50, 30)},
            {"inputs": {"x": "touchScreenX", "y": "touchScreenY"},
             "frame": frame(77, 330, 260, 195),
             "extendedEdges": {"top": 0, "bottom": 0,
                               "left": 0, "right": 0}},
        ],
        "screens": [
            {"inputFrame": frame(0, 0, 256, 192),
             "outputFrame": frame(77, 110, 260, 195)},
            {"inputFrame": frame(0, 192, 256, 192),
             "outputFrame": frame(77, 330, 260, 195)},
        ],
    }
    info = {
        "name": "Mikan Test DS",
        "identifier": "com.yuki1018.mikan.test.ds",
        "gameTypeIdentifier": "com.rileytestut.delta.game.ds",
        "debug": True,
        "representations": {"iphone": {"edgeToEdge": {"portrait": portrait}}},
    }
    return info, {"info.json": json.dumps(info).encode(),
                  "ds_portrait.png": png(414, 896)}


def manic_ps1():
    portrait = {
        "assets": {"resizable": "ps1_portrait.png"},
        "mappingSize": {"width": 414, "height": 896},
        "items": [
            {"inputs": {"up": "up", "down": "down",
                        "left": "left", "right": "right"},
             "frame": frame(24, 540, 120, 120)},
            {"inputs": ["triangle"], "frame": frame(316, 540, 52, 52),
             "asset": {"normal": "triangle.png",
                       "selected": "triangle_pressed.png"}},
            {"inputs": ["circle"], "frame": frame(368, 592, 52, 52)},
            {"inputs": ["cross"], "frame": frame(316, 644, 52, 52)},
            {"inputs": ["square"], "frame": frame(264, 592, 52, 52)},
            {"inputs": ["l1"], "frame": frame(16, 470, 70, 36)},
            {"inputs": ["l2"], "frame": frame(16, 424, 70, 36)},
            {"inputs": ["r1"], "frame": frame(328, 470, 70, 36)},
            {"inputs": ["r2"], "frame": frame(328, 424, 70, 36)},
            {"thumbstick": {"name": "stick.png", "width": 64, "height": 64},
             "inputs": {"up": "leftAnalogStickUp",
                        "down": "leftAnalogStickDown",
                        "left": "leftAnalogStickLeft",
                        "right": "leftAnalogStickRight"},
             "frame": frame(60, 700, 110, 110)},
            {"thumbstick": {"name": "stick.png", "width": 64, "height": 64},
             "inputs": {"up": "rightAnalogStickUp",
                        "down": "rightAnalogStickDown",
                        "left": "rightAnalogStickLeft",
                        "right": "rightAnalogStickRight"},
             "frame": frame(244, 700, 110, 110)},
            {"inputs": ["select"], "frame": frame(120, 830, 70, 30)},
            {"inputs": ["start"], "frame": frame(224, 830, 70, 30)},
            {"inputs": ["menu"], "frame": frame(182, 780, 50, 30)},
            {"inputs": ["screenshot"], "frame": frame(16, 830, 50, 30)},
        ],
        "screens": [{"outputFrame": frame(47, 90, 320, 240)}],
    }
    info = {
        "name": "Mikan Test PS1",
        "identifier": "com.yuki1018.mikan.test.ps1",
        "gameTypeIdentifier": "public.aoshuang.game.ps1",
        "debug": False,
        "representations": {"iphone": {"edgeToEdge": {"portrait": portrait}}},
    }
    return info, {"info.json": json.dumps(info).encode(),
                  "ps1_portrait.png": png(414, 896),
                  "triangle.png": png(52, 52),
                  "triangle_pressed.png": png(52, 52, (90, 90, 90, 255)),
                  "stick.png": png(64, 64)}


def retroarch_overlay():
    cfg = """# Mikan synthetic test overlay
overlays = 2
overlay0_name = "portrait"
overlay0_overlay = bg.png
overlay0_full_screen = true
overlay0_normalized = true
overlay0_descs = 7
overlay0_desc0 = "dpad_area,0.18,0.72,rect,0.16,0.10"
overlay0_desc0_reach_left = 1.4
overlay0_desc1 = "abxy_area,0.82,0.72,rect,0.16,0.10"
overlay0_desc2 = "analog_left,0.30,0.90,radial,0.11,0.06"
overlay0_desc2_overlay = stick.png
overlay0_desc2_movable = true
overlay0_desc2_saturate_pct = 0.75
overlay0_desc2_exclusive = true
overlay0_desc3 = "start,0.58,0.95,rect,0.08,0.025"
overlay0_desc4 = "select,0.42,0.95,rect,0.08,0.025"
overlay0_desc5 = "overlay_next,0.50,0.05,radial,0.05,0.03"
overlay0_desc5_next_target = "landscape"
overlay0_desc6 = "menu_toggle,0.08,0.05,radial,0.05,0.03"
overlay0_desc6_alpha_mod = 2.0
overlay1_name = "landscape"
overlay1_overlay = bg_land.png
overlay1_full_screen = true
overlay1_normalized = true
overlay1_descs = 4
overlay1_desc0 = "left|down,0.10,0.80,radial,0.06,0.10"
overlay1_desc1 = "a,0.90,0.75,radial,0.05,0.09"
overlay1_desc1_overlay = button_a.png
overlay1_desc2 = "b,0.80,0.85,radial,0.05,0.09"
overlay1_desc3 = "overlay_next,0.50,0.08,radial,0.04,0.06"
"""
    files = {"test-overlay.cfg": cfg.encode(),
             "bg.png": png(414, 896, (30, 30, 30, 128)),
             "bg_land.png": png(896, 414, (30, 30, 30, 128)),
             "stick.png": png(64, 64),
             "button_a.png": png(52, 52)}
    return cfg, files


def validate_delta(info, files):
    """Mirror the checks in MKParseDeltaSkin (MKSkin.m)."""
    assert info["name"] and info["identifier"]
    assert info["gameTypeIdentifier"].rsplit(".", 1)[-1]
    reps = info["representations"]
    assert reps
    for device in reps.values():
        for display in device.values():
            for rep in display.values():
                assert rep["mappingSize"]["width"] > 0
                assert rep["mappingSize"]["height"] > 0
                for asset in rep.get("assets", {}).values():
                    assert asset in files, f"missing asset {asset}"
                assert rep["items"]
                for item in rep["items"]:
                    f = item["frame"]
                    assert f["width"] > 0 and f["height"] > 0
                    assert "inputs" in item
                    asset = item.get("asset", {})
                    if isinstance(asset, dict) and "normal" in asset:
                        assert asset["normal"] in files
                    stick = item.get("thumbstick")
                    if stick:
                        assert stick["name"] in files
                for screen in rep.get("screens", []):
                    assert screen["outputFrame"]["width"] > 0


def validate_overlay(cfg, files):
    assert "overlays = 2" in cfg
    for name in ("bg.png", "bg_land.png", "stick.png", "button_a.png"):
        assert name in files and name in cfg


def write_zip(path, files):
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        for name, data in files.items():
            z.writestr(name, data)


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1
               else "/tmp/mikan-skin-fixture")
    out.mkdir(parents=True, exist_ok=True)

    for filename, (info, files) in {
        "test-gba.deltaskin": delta_gba(),
        "test-ds.deltaskin": delta_ds(),
        "test-ps1.manicskin": manic_ps1(),
    }.items():
        validate_delta(info, files)
        write_zip(out / filename, files)
        # Round-trip: the zip must contain a parseable info.json.
        with zipfile.ZipFile(out / filename) as z:
            parsed = json.loads(z.read("info.json"))
            assert parsed["identifier"] == info["identifier"]
        print(f"ok {filename}")

    cfg, files = retroarch_overlay()
    validate_overlay(cfg, files)
    write_zip(out / "test-overlay.zip", files)
    print("ok test-overlay.zip")

    # Broken skin: references an asset that is not in the zip. The
    # importer must reject it with skins.error.missingAsset.
    info, files = delta_gba()
    del files["portrait.png"]
    write_zip(out / "broken.deltaskin", files)
    try:
        validate_delta(info, files)
    except AssertionError:
        print("ok broken.deltaskin (missing asset, must be rejected)")
    else:
        raise SystemExit("broken fixture unexpectedly validated")

    print(f"fixtures in {out}")


if __name__ == "__main__":
    main()
