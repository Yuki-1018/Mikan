// MKSkinCore.h — format-compatibility logic for user-imported controller
// skins (Delta .deltaskin / Manic .manicskin, RetroArch overlays).
//
// Pure C99, no Foundation/UIKit, so tests/test_skin.c can exercise the
// input-name mapping and hit-test geometry off-device. The Objective-C
// parsers in MKSkin.m and the touch view in MKSkinView.m are thin shells
// over these tables/functions; keep the semantics here, not duplicated.
//
// Format compatibility only: no third-party code or assets. Input names
// and geometry rules follow the public format documentation:
//   Delta skins:  https://github.com/noah978/delta-docs (skins/README)
//   Manic skins:  https://manicemu.site/guides/homemade-skins/
//                 (DeltaSkin base format + public.aoshuang.game.* ids
//                 and custom function-button names)
//   RetroArch:    https://docs.libretro.com/development/retroarch/input/overlay/
//
// Button indices match MKRetroButton (libretro RETRO_DEVICE_ID_JOYPAD_*
// order) in Bridge/MKLibretro.h; MKSkin.m static-asserts the match.

#ifndef MK_SKIN_CORE_H
#define MK_SKIN_CORE_H

#include <math.h>
#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif
#include <stddef.h>
#include <stdio.h>
#include <string.h>

#ifdef __cplusplus
extern "C" {
#endif

// Joypad button indices (libretro order).
enum {
    MK_SKIN_BTN_B = 0, MK_SKIN_BTN_Y, MK_SKIN_BTN_SELECT, MK_SKIN_BTN_START,
    MK_SKIN_BTN_UP, MK_SKIN_BTN_DOWN, MK_SKIN_BTN_LEFT, MK_SKIN_BTN_RIGHT,
    MK_SKIN_BTN_A, MK_SKIN_BTN_X, MK_SKIN_BTN_L, MK_SKIN_BTN_R,
    MK_SKIN_BTN_L2, MK_SKIN_BTN_R2, MK_SKIN_BTN_L3, MK_SKIN_BTN_R3,
    MK_SKIN_BTN_COUNT
};

// Direction bitmask for dpad / 8-way areas.
enum {
    MK_SKIN_DIR_UP = 1, MK_SKIN_DIR_DOWN = 2,
    MK_SKIN_DIR_LEFT = 4, MK_SKIN_DIR_RIGHT = 8
};

// Host actions a skin item can trigger instead of (or besides) a button.
typedef enum {
    MK_SKIN_ACTION_NONE = 0,
    MK_SKIN_ACTION_MENU,            // pause menu
    MK_SKIN_ACTION_QUICK_SAVE,      // save state slot 1
    MK_SKIN_ACTION_QUICK_LOAD,      // load state slot 1
    MK_SKIN_ACTION_FAST_FORWARD,    // hold: speed up while held
    MK_SKIN_ACTION_TOGGLE_FAST_FORWARD,
    MK_SKIN_ACTION_FAST_FORWARD_2X, // hold variants (Manic)
    MK_SKIN_ACTION_FAST_FORWARD_3X,
    MK_SKIN_ACTION_FAST_FORWARD_4X,
    MK_SKIN_ACTION_SLOW_MOTION,     // tap: toggle 0.5x (Manic)
    MK_SKIN_ACTION_RESTART,
    MK_SKIN_ACTION_QUIT,
    MK_SKIN_ACTION_CHEATS,
    MK_SKIN_ACTION_SKINS,           // open skin list
    MK_SKIN_ACTION_FILTERS,         // cycle video filter
    MK_SKIN_ACTION_REWIND,          // one rewind step
    MK_SKIN_ACTION_SWAP_DISC,       // next disc, if any
    MK_SKIN_ACTION_NEXT_PAGE        // RetroArch overlay_next
} MKSkinAction;

// What one input name resolved to.
typedef enum {
    MK_SKIN_INPUT_UNSUPPORTED = 0,  // known format, no Mikan equivalent
    MK_SKIN_INPUT_BUTTON,           // .button
    MK_SKIN_INPUT_ACTION,           // .action
    MK_SKIN_INPUT_ANALOG_DIR,       // .stick/.axis/.sign: hold axis at sign
    MK_SKIN_INPUT_DECORATION        // explicitly no input (RetroArch nul)
} MKSkinInputKind;

typedef struct {
    MKSkinInputKind kind;
    int button;        // MK_SKIN_BTN_* when kind == BUTTON
    MKSkinAction action;
    int stick;         // 0 = left, 1 = right (ANALOG_DIR)
    int axis;          // 0 = x, 1 = y (ANALOG_DIR); y down is +1
    int sign;          // -1 / +1 (ANALOG_DIR)
} MKSkinInput;

static inline MKSkinInput mk_skin_input_button(int button) {
    MKSkinInput in; memset(&in, 0, sizeof(in));
    in.kind = MK_SKIN_INPUT_BUTTON; in.button = button; return in;
}
static inline MKSkinInput mk_skin_input_action(MKSkinAction action) {
    MKSkinInput in; memset(&in, 0, sizeof(in));
    in.kind = MK_SKIN_INPUT_ACTION; in.action = action; return in;
}
static inline MKSkinInput mk_skin_input_analog(int stick, int axis, int sign) {
    MKSkinInput in; memset(&in, 0, sizeof(in));
    in.kind = MK_SKIN_INPUT_ANALOG_DIR;
    in.stick = stick; in.axis = axis; in.sign = sign; return in;
}
static inline MKSkinInput mk_skin_input_unsupported(void) {
    MKSkinInput in; memset(&in, 0, sizeof(in));
    in.kind = MK_SKIN_INPUT_UNSUPPORTED; return in;
}

static inline int mk_skin_streq(const char *a, const char *b) {
    return a && b && strcmp(a, b) == 0;
}

// Analog direction names. Delta documents analogStickUp/Down/Left/Right
// for the (single) thumbstick. Manic skins for dual-stick systems need
// left/right variants; the public Manic guide does not enumerate them,
// so accept the obvious spellings as aliases rather than guessing one.
static inline int mk_skin_parse_analog_dir(const char *name, MKSkinInput *out) {
    static const struct { const char *prefix; int stick; } kPrefixes[] = {
        {"analogStick", 0}, {"leftAnalogStick", 0}, {"rightAnalogStick", 1},
        {"leftAnalog", 0}, {"rightAnalog", 1},
        {"lAnalog", 0}, {"rAnalog", 1},
        {"circlePad", 0}, {"cStick", 1}, {"analog", 0},
    };
    static const struct { const char *suffix; int axis; int sign; } kSuffixes[] = {
        {"Up", 1, -1}, {"Down", 1, 1}, {"Left", 0, -1}, {"Right", 0, 1},
    };
    if (!name) return 0;
    for (size_t i = 0; i < sizeof(kPrefixes) / sizeof(kPrefixes[0]); i++) {
        size_t plen = strlen(kPrefixes[i].prefix);
        if (strncmp(name, kPrefixes[i].prefix, plen) != 0) continue;
        for (size_t j = 0; j < sizeof(kSuffixes) / sizeof(kSuffixes[0]); j++) {
            if (strcmp(name + plen, kSuffixes[j].suffix) == 0) {
                *out = mk_skin_input_analog(kPrefixes[i].stick,
                                            kSuffixes[j].axis,
                                            kSuffixes[j].sign);
                return 1;
            }
        }
    }
    return 0;
}

// Resolve one Delta/Manic input name for a Mikan system identifier
// ("gba", "n64", "psx", ...; may be NULL for system-independent names).
// System matters where the same name means different physical buttons
// in Mikan's built-in layouts (N64 Z/C-buttons, GameCube Z, Wii 1/2/+/-,
// PlayStation shapes). Those match MKRetroPlayViewController's layouts.
static inline MKSkinInput mk_skin_delta_input(const char *name,
                                              const char *system) {
    if (!name || !name[0]) return mk_skin_input_unsupported();
    MKSkinInput analog;
    if (mk_skin_parse_analog_dir(name, &analog)) return analog;

    // Face / shoulder / system buttons shared by Delta and Manic.
    if (mk_skin_streq(name, "a")) return mk_skin_input_button(MK_SKIN_BTN_A);
    if (mk_skin_streq(name, "b")) return mk_skin_input_button(MK_SKIN_BTN_B);
    if (mk_skin_streq(name, "x")) return mk_skin_input_button(MK_SKIN_BTN_X);
    if (mk_skin_streq(name, "y")) return mk_skin_input_button(MK_SKIN_BTN_Y);
    if (mk_skin_streq(name, "l") || mk_skin_streq(name, "l1"))
        return mk_skin_input_button(MK_SKIN_BTN_L);
    if (mk_skin_streq(name, "r") || mk_skin_streq(name, "r1"))
        return mk_skin_input_button(MK_SKIN_BTN_R);
    if (mk_skin_streq(name, "l2") || mk_skin_streq(name, "zl"))
        return mk_skin_input_button(MK_SKIN_BTN_L2);
    if (mk_skin_streq(name, "r2") || mk_skin_streq(name, "zr"))
        return mk_skin_input_button(MK_SKIN_BTN_R2);
    if (mk_skin_streq(name, "l3")) return mk_skin_input_button(MK_SKIN_BTN_L3);
    if (mk_skin_streq(name, "r3")) return mk_skin_input_button(MK_SKIN_BTN_R3);
    if (mk_skin_streq(name, "start")) return mk_skin_input_button(MK_SKIN_BTN_START);
    if (mk_skin_streq(name, "select")) return mk_skin_input_button(MK_SKIN_BTN_SELECT);
    if (mk_skin_streq(name, "up")) return mk_skin_input_button(MK_SKIN_BTN_UP);
    if (mk_skin_streq(name, "down")) return mk_skin_input_button(MK_SKIN_BTN_DOWN);
    if (mk_skin_streq(name, "left")) return mk_skin_input_button(MK_SKIN_BTN_LEFT);
    if (mk_skin_streq(name, "right")) return mk_skin_input_button(MK_SKIN_BTN_RIGHT);

    // PlayStation shapes (Manic PS1/PSP/PS2 skins). Mikan's built-in
    // diamond is triangle=X, square=Y, circle=A, cross=B.
    if (mk_skin_streq(name, "triangle")) return mk_skin_input_button(MK_SKIN_BTN_X);
    if (mk_skin_streq(name, "square")) return mk_skin_input_button(MK_SKIN_BTN_Y);
    if (mk_skin_streq(name, "circle")) return mk_skin_input_button(MK_SKIN_BTN_A);
    if (mk_skin_streq(name, "cross")) return mk_skin_input_button(MK_SKIN_BTN_B);

    // N64 C-buttons and Z, matching the built-in N64 layout
    // (C-up=X, C-left=Y, C-right=R2, C-down=L2, Z=L3).
    if (mk_skin_streq(name, "cUp")) return mk_skin_input_button(MK_SKIN_BTN_X);
    if (mk_skin_streq(name, "cLeft")) return mk_skin_input_button(MK_SKIN_BTN_Y);
    if (mk_skin_streq(name, "cRight")) return mk_skin_input_button(MK_SKIN_BTN_R2);
    if (mk_skin_streq(name, "cDown")) return mk_skin_input_button(MK_SKIN_BTN_L2);
    if (mk_skin_streq(name, "z")) {
        // GameCube Z sits with the right trigger in the built-in layout;
        // everywhere else (N64, Genesis-style) it is the extra trigger.
        if (mk_skin_streq(system, "gc"))
            return mk_skin_input_button(MK_SKIN_BTN_R2);
        return mk_skin_input_button(MK_SKIN_BTN_L3);
    }
    // Genesis 6-button extras have no Mikan system; map to the nearest
    // RetroPad buttons so a Manic MD skin assigned by hand still works.
    if (mk_skin_streq(name, "c")) return mk_skin_input_button(MK_SKIN_BTN_R);
    if (mk_skin_streq(name, "mode")) return mk_skin_input_button(MK_SKIN_BTN_SELECT);

    // Wii Remote (Manic Wii skins): 1/2 and +/- as in the built-in layout.
    if (mk_skin_streq(name, "1")) return mk_skin_input_button(MK_SKIN_BTN_Y);
    if (mk_skin_streq(name, "2")) return mk_skin_input_button(MK_SKIN_BTN_X);
    if (mk_skin_streq(name, "plus") || mk_skin_streq(name, "+"))
        return mk_skin_input_button(MK_SKIN_BTN_START);
    if (mk_skin_streq(name, "minus") || mk_skin_streq(name, "-"))
        return mk_skin_input_button(MK_SKIN_BTN_SELECT);
    if (mk_skin_streq(name, "home")) return mk_skin_input_action(MK_SKIN_ACTION_MENU);

    // Delta custom buttons + Manic function buttons (public guide).
    if (mk_skin_streq(name, "menu")) return mk_skin_input_action(MK_SKIN_ACTION_MENU);
    if (mk_skin_streq(name, "quickSave")) return mk_skin_input_action(MK_SKIN_ACTION_QUICK_SAVE);
    if (mk_skin_streq(name, "quickLoad")) return mk_skin_input_action(MK_SKIN_ACTION_QUICK_LOAD);
    if (mk_skin_streq(name, "fastForward")) return mk_skin_input_action(MK_SKIN_ACTION_FAST_FORWARD);
    if (mk_skin_streq(name, "toggleFastForward")) return mk_skin_input_action(MK_SKIN_ACTION_TOGGLE_FAST_FORWARD);
    if (mk_skin_streq(name, "fastForward2x")) return mk_skin_input_action(MK_SKIN_ACTION_FAST_FORWARD_2X);
    if (mk_skin_streq(name, "fastForward3x")) return mk_skin_input_action(MK_SKIN_ACTION_FAST_FORWARD_3X);
    if (mk_skin_streq(name, "fastForward4x")) return mk_skin_input_action(MK_SKIN_ACTION_FAST_FORWARD_4X);
    if (mk_skin_streq(name, "slowMotion")) return mk_skin_input_action(MK_SKIN_ACTION_SLOW_MOTION);
    if (mk_skin_streq(name, "restart")) return mk_skin_input_action(MK_SKIN_ACTION_RESTART);
    if (mk_skin_streq(name, "quit")) return mk_skin_input_action(MK_SKIN_ACTION_QUIT);
    if (mk_skin_streq(name, "cheatCodes")) return mk_skin_input_action(MK_SKIN_ACTION_CHEATS);
    if (mk_skin_streq(name, "saveStates")) return mk_skin_input_action(MK_SKIN_ACTION_MENU);
    if (mk_skin_streq(name, "skins")) return mk_skin_input_action(MK_SKIN_ACTION_SKINS);
    if (mk_skin_streq(name, "filters")) return mk_skin_input_action(MK_SKIN_ACTION_FILTERS);
    if (mk_skin_streq(name, "rewind")) return mk_skin_input_action(MK_SKIN_ACTION_REWIND);
    if (mk_skin_streq(name, "swapDisk")) return mk_skin_input_action(MK_SKIN_ACTION_SWAP_DISC);

    // Everything else (screenshot, flex, volume, reverseScreens,
    // toggleAnalog, palette, shake, amiibo, homeMenu, tvType, ...):
    // no Mikan equivalent. The parser counts these and the import UI
    // tells the user how many buttons will not do anything.
    return mk_skin_input_unsupported();
}

// Resolve one RetroArch overlay bind name (single bind, no "|" pipes;
// the parser splits those). Names follow RetroArch's input bind map.
static inline MKSkinInput mk_skin_retroarch_bind(const char *name) {
    if (!name || !name[0]) return mk_skin_input_unsupported();
    if (mk_skin_streq(name, "nul")) {
        MKSkinInput in; memset(&in, 0, sizeof(in));
        in.kind = MK_SKIN_INPUT_DECORATION; return in;
    }
    static const struct { const char *name; int button; } kButtons[] = {
        {"b", MK_SKIN_BTN_B}, {"y", MK_SKIN_BTN_Y},
        {"select", MK_SKIN_BTN_SELECT}, {"start", MK_SKIN_BTN_START},
        {"up", MK_SKIN_BTN_UP}, {"down", MK_SKIN_BTN_DOWN},
        {"left", MK_SKIN_BTN_LEFT}, {"right", MK_SKIN_BTN_RIGHT},
        {"a", MK_SKIN_BTN_A}, {"x", MK_SKIN_BTN_X},
        {"l", MK_SKIN_BTN_L}, {"r", MK_SKIN_BTN_R},
        {"l2", MK_SKIN_BTN_L2}, {"r2", MK_SKIN_BTN_R2},
        {"l3", MK_SKIN_BTN_L3}, {"r3", MK_SKIN_BTN_R3},
    };
    for (size_t i = 0; i < sizeof(kButtons) / sizeof(kButtons[0]); i++)
        if (mk_skin_streq(name, kButtons[i].name))
            return mk_skin_input_button(kButtons[i].button);

    // Analog axis binds, e.g. l_x_plus / r_y_minus (used to redefine
    // dpad_area/abxy_area directions and as plain descs).
    if ((name[0] == 'l' || name[0] == 'r') && name[1] == '_' &&
        (name[2] == 'x' || name[2] == 'y') && name[3] == '_') {
        int stick = name[0] == 'r' ? 1 : 0;
        int axis = name[2] == 'y' ? 1 : 0;
        if (mk_skin_streq(name + 4, "plus"))
            return mk_skin_input_analog(stick, axis, 1);
        if (mk_skin_streq(name + 4, "minus"))
            return mk_skin_input_analog(stick, axis, -1);
    }

    if (mk_skin_streq(name, "overlay_next"))
        return mk_skin_input_action(MK_SKIN_ACTION_NEXT_PAGE);
    if (mk_skin_streq(name, "menu_toggle") ||
        mk_skin_streq(name, "pause_toggle"))
        return mk_skin_input_action(MK_SKIN_ACTION_MENU);
    if (mk_skin_streq(name, "save_state"))
        return mk_skin_input_action(MK_SKIN_ACTION_QUICK_SAVE);
    if (mk_skin_streq(name, "load_state"))
        return mk_skin_input_action(MK_SKIN_ACTION_QUICK_LOAD);
    if (mk_skin_streq(name, "hold_fast_forward"))
        return mk_skin_input_action(MK_SKIN_ACTION_FAST_FORWARD);
    if (mk_skin_streq(name, "toggle_fast_forward"))
        return mk_skin_input_action(MK_SKIN_ACTION_TOGGLE_FAST_FORWARD);
    if (mk_skin_streq(name, "hold_slowmotion") ||
        mk_skin_streq(name, "toggle_slowmotion"))
        return mk_skin_input_action(MK_SKIN_ACTION_SLOW_MOTION);
    if (mk_skin_streq(name, "rewind"))
        return mk_skin_input_action(MK_SKIN_ACTION_REWIND);
    if (mk_skin_streq(name, "reset"))
        return mk_skin_input_action(MK_SKIN_ACTION_RESTART);
    if (mk_skin_streq(name, "exit_emulator"))
        return mk_skin_input_action(MK_SKIN_ACTION_QUIT);
    if (mk_skin_streq(name, "disk_eject_toggle") ||
        mk_skin_streq(name, "disk_next") ||
        mk_skin_streq(name, "disk_prev"))
        return mk_skin_input_action(MK_SKIN_ACTION_SWAP_DISC);

    // retrok_* keyboard binds, screenshot, state_slot_*, cheat_*,
    // volume_*, etc.: no equivalent in the libretro host.
    return mk_skin_input_unsupported();
}

// Map a Delta/Manic gameTypeIdentifier to Mikan system identifiers.
// Writes up to `capacity` pointers into `out` (string literals) and
// returns the count. Returns 0 for an unrecognized identifier and -1
// for a recognized system Mikan cannot skin (no such system, or the
// 3DS/Wii U play screens, which keep their own layouts).
static inline int mk_skin_game_type_systems(const char *game_type,
                                            const char **out,
                                            int capacity) {
    static const struct {
        const char *suffix;       // after the last '.'
        const char *systems[2];
        int count;                // -1 = recognized but unsupported
    } kTable[] = {
        // Delta: com.rileytestut.delta.game.<suffix>
        // Manic: public.aoshuang.game.<suffix>
        {"gb",  {"gb", NULL}, 1},
        {"gbc", {"gb", "gbc"}, 2},   // Delta GBC skins cover GB too
        {"gba", {"gba", NULL}, 1},
        {"nes", {"nes", NULL}, 1},
        {"snes", {"snes", NULL}, 1},
        {"n64", {"n64", NULL}, 1},
        {"ds",  {"nds", NULL}, 1},
        {"ps1", {"psx", NULL}, 1},   // Manic only
        {"psp", {"psp", NULL}, 1},   // Manic only
        {"ps2", {"ps2", NULL}, 1},   // Manic only
        {"ngc", {"gc", NULL}, 1},    // Manic only
        {"wii", {"wii", NULL}, 1},   // Manic only
        // Recognized, but Mikan has no such system (or no skinnable
        // play screen for it): import must say so, not guess.
        {"genesis", {NULL, NULL}, -1},
        {"md", {NULL, NULL}, -1},
        {"3ds", {NULL, NULL}, -1},
        {"psv", {NULL, NULL}, -1},
        {"wsc", {NULL, NULL}, -1},
        {"flash", {NULL, NULL}, -1},
        {"amiga", {NULL, NULL}, -1},
        {"c64", {NULL, NULL}, -1},
        {"ngp", {NULL, NULL}, -1},
        {"pce", {NULL, NULL}, -1},
        {"symbian", {NULL, NULL}, -1},
        {"dos", {NULL, NULL}, -1},
        {"j2me", {NULL, NULL}, -1},
        {"doom", {NULL, NULL}, -1},
        {"jaguar", {NULL, NULL}, -1},
        {"lynx", {NULL, NULL}, -1},
        {"7800", {NULL, NULL}, -1},
        {"5200", {NULL, NULL}, -1},
        {"2600", {NULL, NULL}, -1},
        {"arcade", {NULL, NULL}, -1},
        {"dc", {NULL, NULL}, -1},
        {"pm", {NULL, NULL}, -1},
        {"vb", {NULL, NULL}, -1},
        {"ss", {NULL, NULL}, -1},
        {"mcd", {NULL, NULL}, -1},
        {"32x", {NULL, NULL}, -1},
        {"ms", {NULL, NULL}, -1},
        {"gg", {NULL, NULL}, -1},
        {"sg1000", {NULL, NULL}, -1},
    };
    if (!game_type) return 0;
    int is_delta = strncmp(game_type, "com.rileytestut.delta.game.", 27) == 0;
    int is_manic = strncmp(game_type, "public.aoshuang.game.", 21) == 0;
    if (!is_delta && !is_manic) return 0;
    const char *suffix = strrchr(game_type, '.');
    if (!suffix || !suffix[1]) return 0;
    suffix++;
    for (size_t i = 0; i < sizeof(kTable) / sizeof(kTable[0]); i++) {
        if (strcmp(suffix, kTable[i].suffix) != 0) continue;
        if (kTable[i].count < 0) return -1;
        int n = kTable[i].count < capacity ? kTable[i].count : capacity;
        for (int j = 0; j < n; j++) out[j] = kTable[i].systems[j];
        return kTable[i].count;
    }
    return 0;
}

// --- Geometry -------------------------------------------------------

// Delta dpad: the frame is divided into a 3x3 grid; corners press two
// directions, the center is neutral. relX/relY are 0..1 across the
// item frame (extendedEdges padding is NOT part of the grid; callers
// clamp padding touches to the nearest edge cell, see MKSkinView).
static inline int mk_skin_dpad_directions(double rel_x, double rel_y) {
    int dirs = 0;
    if (rel_y < 1.0 / 3.0) dirs |= MK_SKIN_DIR_UP;
    else if (rel_y > 2.0 / 3.0) dirs |= MK_SKIN_DIR_DOWN;
    if (rel_x < 1.0 / 3.0) dirs |= MK_SKIN_DIR_LEFT;
    else if (rel_x > 2.0 / 3.0) dirs |= MK_SKIN_DIR_RIGHT;
    return dirs;
}

// RetroArch dpad_area/abxy_area: 8-way by angle from the hitbox center,
// 45-degree sectors, no neutral center. dx/dy in screen space (y down),
// already normalized by the hitbox ranges so sectors are symmetric.
static inline int mk_skin_area8_directions(double dx, double dy) {
    if (dx == 0 && dy == 0) return 0;
    double angle = atan2(-dy, dx); // math angle, up = +90deg
    // Sector index 0..7 starting at right, counterclockwise.
    int sector = (int)floor((angle + M_PI / 8.0) / (M_PI / 4.0));
    sector = ((sector % 8) + 8) % 8;
    static const int kSectors[8] = {
        MK_SKIN_DIR_RIGHT,
        MK_SKIN_DIR_RIGHT | MK_SKIN_DIR_UP,
        MK_SKIN_DIR_UP,
        MK_SKIN_DIR_UP | MK_SKIN_DIR_LEFT,
        MK_SKIN_DIR_LEFT,
        MK_SKIN_DIR_LEFT | MK_SKIN_DIR_DOWN,
        MK_SKIN_DIR_DOWN,
        MK_SKIN_DIR_DOWN | MK_SKIN_DIR_RIGHT,
    };
    return kSectors[sector];
}

// Thumbstick vector: dx/dy from the frame center, half_w/half_h the
// frame half-size (travel radius). Magnitude clamps to 1 on a circle;
// `saturate` (0..1, RetroArch saturate_pct; 1 = off) makes the inner
// fraction contain the full range. `deadzone` (0..1) zeroes small
// deflections and rescales the rest. Output y is down-positive, which
// is what MKLibretroSession setAnalogX:y: expects.
static inline void mk_skin_stick_vector(double dx, double dy,
                                        double half_w, double half_h,
                                        double deadzone, double saturate,
                                        double *out_x, double *out_y) {
    double x = half_w > 0 ? dx / half_w : 0;
    double y = half_h > 0 ? dy / half_h : 0;
    if (saturate > 0 && saturate < 1) { x /= saturate; y /= saturate; }
    double len = hypot(x, y);
    if (len > 1) { x /= len; y /= len; len = 1; }
    if (deadzone > 0) {
        if (len <= deadzone) { x = 0; y = 0; }
        else {
            double scaled = (len - deadzone) / (1 - deadzone);
            x *= scaled / len; y *= scaled / len;
        }
    }
    *out_x = x; *out_y = y;
}

// RetroArch hitboxes: center + range (half-extents), radial or rect,
// with per-side reach multipliers (1 = unchanged, 0 = no hitbox).
static inline int mk_skin_hit_test(double px, double py,
                                   double cx, double cy,
                                   double range_x, double range_y,
                                   int radial,
                                   double reach_left, double reach_right,
                                   double reach_up, double reach_down) {
    double dx = px - cx, dy = py - cy;
    double rx = range_x * (dx < 0 ? reach_left : reach_right);
    double ry = range_y * (dy < 0 ? reach_up : reach_down);
    if (rx <= 0 || ry <= 0) return 0;
    if (radial) {
        double nx = dx / rx, ny = dy / ry;
        return nx * nx + ny * ny <= 1;
    }
    return fabs(dx) <= rx && fabs(dy) <= ry;
}

// Parse one RetroArch desc value:
//   "bind[|bind...],x,y,radial|rect,range_x,range_y"
// Copies the bind part into bind_buf. Returns 1 on success.
static inline int mk_skin_parse_desc(const char *value,
                                     char *bind_buf, size_t bind_capacity,
                                     double *x, double *y, int *radial,
                                     double *range_x, double *range_y) {
    if (!value || !bind_buf || bind_capacity == 0) return 0;
    const char *comma = strchr(value, ',');
    if (!comma) return 0;
    size_t bind_len = (size_t)(comma - value);
    if (bind_len == 0 || bind_len >= bind_capacity) return 0;
    memcpy(bind_buf, value, bind_len);
    bind_buf[bind_len] = '\0';
    // Trim spaces around the bind part.
    while (bind_len > 0 && bind_buf[bind_len - 1] == ' ')
        bind_buf[--bind_len] = '\0';
    char shape[16];
    double px, py, prx, pry;
    int consumed = 0;
    if (sscanf(comma + 1, " %lf , %lf , %15[^,] , %lf , %lf %n",
               &px, &py, shape, &prx, &pry, &consumed) != 5)
        return 0;
    // Trim trailing space in shape token.
    size_t slen = strlen(shape);
    while (slen > 0 && shape[slen - 1] == ' ') shape[--slen] = '\0';
    if (strcmp(shape, "radial") == 0) *radial = 1;
    else if (strcmp(shape, "rect") == 0) *radial = 0;
    else return 0;
    if (!(prx > 0) || !(pry > 0)) return 0;
    *x = px; *y = py; *range_x = prx; *range_y = pry;
    return 1;
}

#ifdef __cplusplus
}
#endif

#endif // MK_SKIN_CORE_H
