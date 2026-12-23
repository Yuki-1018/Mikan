// Off-device tests for Mikan/MKSkinCore.h (skin format compatibility:
// Delta/Manic input names, RetroArch binds, game-type mapping, and
// hit-test geometry). Build:
//   cc -std=c99 -Wall -Wextra -o /tmp/test_skin tests/test_skin.c -lm
#include "../Mikan/MKSkinCore.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

static void test_delta_inputs(void) {
    MKSkinInput in;
    in = mk_skin_delta_input("a", "gba");
    assert(in.kind == MK_SKIN_INPUT_BUTTON && in.button == MK_SKIN_BTN_A);
    in = mk_skin_delta_input("l", "gba");
    assert(in.button == MK_SKIN_BTN_L);
    in = mk_skin_delta_input("select", "nes");
    assert(in.button == MK_SKIN_BTN_SELECT);
    // N64 C-buttons / Z match Mikan's built-in N64 layout.
    assert(mk_skin_delta_input("cUp", "n64").button == MK_SKIN_BTN_X);
    assert(mk_skin_delta_input("cLeft", "n64").button == MK_SKIN_BTN_Y);
    assert(mk_skin_delta_input("cRight", "n64").button == MK_SKIN_BTN_R2);
    assert(mk_skin_delta_input("cDown", "n64").button == MK_SKIN_BTN_L2);
    assert(mk_skin_delta_input("z", "n64").button == MK_SKIN_BTN_L3);
    assert(mk_skin_delta_input("z", "gc").button == MK_SKIN_BTN_R2);
    // PlayStation shapes (Manic) match the built-in diamond.
    assert(mk_skin_delta_input("triangle", "psx").button == MK_SKIN_BTN_X);
    assert(mk_skin_delta_input("square", "psx").button == MK_SKIN_BTN_Y);
    assert(mk_skin_delta_input("circle", "psx").button == MK_SKIN_BTN_A);
    assert(mk_skin_delta_input("cross", "psx").button == MK_SKIN_BTN_B);
    assert(mk_skin_delta_input("l2", "ps2").button == MK_SKIN_BTN_L2);
    assert(mk_skin_delta_input("r3", "ps2").button == MK_SKIN_BTN_R3);
    // Wii Remote extras.
    assert(mk_skin_delta_input("1", "wii").button == MK_SKIN_BTN_Y);
    assert(mk_skin_delta_input("plus", "wii").button == MK_SKIN_BTN_START);
    // Host actions.
    in = mk_skin_delta_input("menu", "gba");
    assert(in.kind == MK_SKIN_INPUT_ACTION &&
           in.action == MK_SKIN_ACTION_MENU);
    assert(mk_skin_delta_input("quickSave", "gba").action ==
           MK_SKIN_ACTION_QUICK_SAVE);
    assert(mk_skin_delta_input("toggleFastForward", "gba").action ==
           MK_SKIN_ACTION_TOGGLE_FAST_FORWARD);
    assert(mk_skin_delta_input("restart", "psx").action ==
           MK_SKIN_ACTION_RESTART);
    // Analog directions, Delta spelling and dual-stick aliases.
    in = mk_skin_delta_input("analogStickUp", "n64");
    assert(in.kind == MK_SKIN_INPUT_ANALOG_DIR && in.stick == 0 &&
           in.axis == 1 && in.sign == -1);
    in = mk_skin_delta_input("rightAnalogStickLeft", "psx");
    assert(in.kind == MK_SKIN_INPUT_ANALOG_DIR && in.stick == 1 &&
           in.axis == 0 && in.sign == -1);
    in = mk_skin_delta_input("cStickDown", "gc");
    assert(in.stick == 1 && in.axis == 1 && in.sign == 1);
    // No Mikan equivalent: reported, not guessed.
    assert(mk_skin_delta_input("screenshot", "gba").kind ==
           MK_SKIN_INPUT_UNSUPPORTED);
    assert(mk_skin_delta_input("flex", "gba").kind ==
           MK_SKIN_INPUT_UNSUPPORTED);
    assert(mk_skin_delta_input("", "gba").kind ==
           MK_SKIN_INPUT_UNSUPPORTED);
    assert(mk_skin_delta_input(NULL, "gba").kind ==
           MK_SKIN_INPUT_UNSUPPORTED);
}

static void test_retroarch_binds(void) {
    assert(mk_skin_retroarch_bind("a").button == MK_SKIN_BTN_A);
    assert(mk_skin_retroarch_bind("l2").button == MK_SKIN_BTN_L2);
    assert(mk_skin_retroarch_bind("nul").kind == MK_SKIN_INPUT_DECORATION);
    assert(mk_skin_retroarch_bind("overlay_next").action ==
           MK_SKIN_ACTION_NEXT_PAGE);
    assert(mk_skin_retroarch_bind("menu_toggle").action ==
           MK_SKIN_ACTION_MENU);
    assert(mk_skin_retroarch_bind("hold_fast_forward").action ==
           MK_SKIN_ACTION_FAST_FORWARD);
    MKSkinInput in = mk_skin_retroarch_bind("r_y_minus");
    assert(in.kind == MK_SKIN_INPUT_ANALOG_DIR && in.stick == 1 &&
           in.axis == 1 && in.sign == -1);
    in = mk_skin_retroarch_bind("l_x_plus");
    assert(in.stick == 0 && in.axis == 0 && in.sign == 1);
    assert(mk_skin_retroarch_bind("retrok_a").kind ==
           MK_SKIN_INPUT_UNSUPPORTED);
    assert(mk_skin_retroarch_bind("screenshot").kind ==
           MK_SKIN_INPUT_UNSUPPORTED);
}

static void test_game_types(void) {
    const char *systems[2];
    assert(mk_skin_game_type_systems("com.rileytestut.delta.game.gba",
                                     systems, 2) == 1);
    assert(strcmp(systems[0], "gba") == 0);
    // Delta GBC skins cover GB too.
    assert(mk_skin_game_type_systems("com.rileytestut.delta.game.gbc",
                                     systems, 2) == 2);
    assert(strcmp(systems[0], "gb") == 0 &&
           strcmp(systems[1], "gbc") == 0);
    assert(mk_skin_game_type_systems("com.rileytestut.delta.game.ds",
                                     systems, 2) == 1);
    assert(strcmp(systems[0], "nds") == 0);
    // Manic identifiers.
    assert(mk_skin_game_type_systems("public.aoshuang.game.ps1",
                                     systems, 2) == 1);
    assert(strcmp(systems[0], "psx") == 0);
    assert(mk_skin_game_type_systems("public.aoshuang.game.ngc",
                                     systems, 2) == 1);
    assert(strcmp(systems[0], "gc") == 0);
    assert(mk_skin_game_type_systems("public.aoshuang.game.gb",
                                     systems, 2) == 1);
    // Recognized but not skinnable in Mikan.
    assert(mk_skin_game_type_systems("com.rileytestut.delta.game.genesis",
                                     systems, 2) == -1);
    assert(mk_skin_game_type_systems("public.aoshuang.game.3ds",
                                     systems, 2) == -1);
    assert(mk_skin_game_type_systems("public.aoshuang.game.psv",
                                     systems, 2) == -1);
    // Unknown.
    assert(mk_skin_game_type_systems("com.example.game.gba",
                                     systems, 2) == 0);
    assert(mk_skin_game_type_systems(NULL, systems, 2) == 0);
}

static void test_geometry(void) {
    // D-pad 3x3: center neutral, edges single, corners double.
    assert(mk_skin_dpad_directions(0.5, 0.5) == 0);
    assert(mk_skin_dpad_directions(0.5, 0.1) == MK_SKIN_DIR_UP);
    assert(mk_skin_dpad_directions(0.1, 0.5) == MK_SKIN_DIR_LEFT);
    assert(mk_skin_dpad_directions(0.1, 0.1) ==
           (MK_SKIN_DIR_UP | MK_SKIN_DIR_LEFT));
    assert(mk_skin_dpad_directions(0.9, 0.9) ==
           (MK_SKIN_DIR_DOWN | MK_SKIN_DIR_RIGHT));

    // 8-way areas by angle, no neutral center.
    assert(mk_skin_area8_directions(1, 0) == MK_SKIN_DIR_RIGHT);
    assert(mk_skin_area8_directions(0, -1) == MK_SKIN_DIR_UP);
    assert(mk_skin_area8_directions(0, 1) == MK_SKIN_DIR_DOWN);
    assert(mk_skin_area8_directions(-1, 0) == MK_SKIN_DIR_LEFT);
    assert(mk_skin_area8_directions(1, -1) ==
           (MK_SKIN_DIR_RIGHT | MK_SKIN_DIR_UP));
    assert(mk_skin_area8_directions(-1, 1) ==
           (MK_SKIN_DIR_LEFT | MK_SKIN_DIR_DOWN));
    assert(mk_skin_area8_directions(0, 0) == 0);

    // Stick vector: clamp, deadzone, saturation.
    double x, y;
    mk_skin_stick_vector(100, 0, 50, 50, 0, 1, &x, &y);
    assert(x == 1 && y == 0);
    mk_skin_stick_vector(0, 25, 50, 50, 0, 1, &x, &y);
    assert(x == 0 && y == 0.5);
    mk_skin_stick_vector(2, 0, 50, 50, 0.1, 1, &x, &y);
    assert(x == 0 && y == 0); // inside deadzone
    mk_skin_stick_vector(25, 0, 50, 50, 0, 0.5, &x, &y);
    assert(x == 1); // saturate_pct: inner half is the full range
    mk_skin_stick_vector(30, 40, 50, 50, 0, 1, &x, &y);
    assert(x > 0.59 && x < 0.61 && y > 0.79 && y < 0.81);

    // Hitboxes: rect vs radial, reach per side, zero reach = none.
    assert(mk_skin_hit_test(10, 10, 0, 0, 10, 10, 0, 1, 1, 1, 1));
    assert(!mk_skin_hit_test(10, 10, 0, 0, 10, 10, 1, 1, 1, 1, 1));
    assert(mk_skin_hit_test(0, 10, 0, 0, 10, 10, 1, 1, 1, 1, 1));
    assert(mk_skin_hit_test(-15, 0, 0, 0, 10, 10, 0, 2, 1, 1, 1));
    assert(!mk_skin_hit_test(15, 0, 0, 0, 10, 10, 0, 2, 1, 1, 1));
    assert(!mk_skin_hit_test(-1, 0, 0, 0, 10, 10, 0, 0, 1, 1, 1));
    assert(!mk_skin_hit_test(0, 0, 0, 0, 10, 10, 0, 0, 0, 1, 1));
}

static void test_desc_parsing(void) {
    char bind[64];
    double x, y, rx, ry;
    int radial;
    assert(mk_skin_parse_desc("a,0.85,0.57,radial,0.05,0.09",
                              bind, sizeof(bind), &x, &y, &radial,
                              &rx, &ry));
    assert(strcmp(bind, "a") == 0 && radial == 1);
    assert(x > 0.849 && x < 0.851 && ry > 0.089 && ry < 0.091);
    assert(mk_skin_parse_desc("left|up,32,64,rect,10,20",
                              bind, sizeof(bind), &x, &y, &radial,
                              &rx, &ry));
    assert(strcmp(bind, "left|up") == 0 && radial == 0 && x == 32);
    assert(mk_skin_parse_desc("dpad_area, 0.15, 0.57, rect, 0.11, 0.19",
                              bind, sizeof(bind), &x, &y, &radial,
                              &rx, &ry));
    assert(strcmp(bind, "dpad_area") == 0);
    assert(!mk_skin_parse_desc("a,0.5,0.5,circle,0.1,0.1",
                               bind, sizeof(bind), &x, &y, &radial,
                               &rx, &ry));
    assert(!mk_skin_parse_desc("a,0.5,0.5,radial,0,0.1",
                               bind, sizeof(bind), &x, &y, &radial,
                               &rx, &ry));
    assert(!mk_skin_parse_desc("nonsense",
                               bind, sizeof(bind), &x, &y, &radial,
                               &rx, &ry));
}

int main(void) {
    test_delta_inputs();
    test_retroarch_binds();
    test_game_types();
    test_geometry();
    test_desc_parsing();
    printf("test_skin: all tests passed\n");
    return 0;
}
