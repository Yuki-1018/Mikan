#import <UIKit/UIKit.h>
#import "MKCore.h"

NS_ASSUME_NONNULL_BEGIN

/// User customization shared by the library, settings and play
/// screens: accent color, touch-controller opacity/size, and
/// per-game play settings. Everything is free and local
/// (NSUserDefaults); no account or sync involved.
@interface MKPrefs : NSObject

/// Accent choices, index 0 = Mikan orange (the original design).
+ (NSArray<UIColor *> *)accentColors;
/// Localizable.strings keys matching accentColors order.
+ (NSArray<NSString *> *)accentNameKeys;
+ (NSInteger)accentIndex;
+ (void)setAccentIndex:(NSInteger)index;
+ (UIColor *)accentColor;
/// Apply the accent to every connected window (live theme change).
+ (void)applyAccentToWindows;

/// Touch-controller opacity multiplier, 0.3...1.0 (default 1.0,
/// the original translucency).
+ (double)controllerOpacity;
+ (void)setControllerOpacity:(double)value;
/// Touch-controller size scale, 0.8...1.2 (default 1.0).
+ (double)controllerScale;
+ (void)setControllerScale:(double)value;

/// Rewind: periodic in-memory save-state snapshots the player can
/// step back through. Default off (each snapshot serializes the
/// whole machine on the emulation thread, a brief hitch, and the
/// buffer holds up to ~256 MB). Interval 1-10 s (default 2),
/// buffered length 15-120 s (default 60); the byte cap may shorten
/// the effective length for games with large states.
+ (BOOL)rewindEnabled;
+ (void)setRewindEnabled:(BOOL)enabled;
+ (NSInteger)rewindIntervalSeconds;
+ (void)setRewindIntervalSeconds:(NSInteger)seconds;
+ (NSInteger)rewindLengthSeconds;
+ (void)setRewindLengthSeconds:(NSInteger)seconds;

/// Per-game play settings keyed by title ID. Returns nil when the
/// game was never customized; keys: speed (NSNumber), swap and
/// single (NSNumber BOOL).
+ (nullable NSDictionary<NSString *, NSNumber *> *)perGameSettingsForTitleID:(uint64_t)titleID;
+ (void)savePerGameSettings:(NSDictionary<NSString *, NSNumber *> *)settings
                 forTitleID:(uint64_t)titleID;

/// Drag-to-position touch-controller layout. Offsets are stored per
/// orientation (portrait and landscape separately) as normalized
/// center offsets (dx / view width, dy / view height) keyed by
/// control ID, so a layout survives rotation and window resizing.
/// Control IDs: the button slot IDs below plus @"dpad",
/// @"circlePad", @"cStick" and @"menu".
+ (CGPoint)controlLayoutOffsetForID:(NSString *)controlID portrait:(BOOL)portrait;
+ (void)setControlLayoutOffset:(CGPoint)offset
                       forID:(NSString *)controlID
                    portrait:(BOOL)portrait;
+ (void)resetControlLayoutPortrait:(BOOL)portrait;
/// Per-system layout (libretro systems, Wii U, future PS2): same
/// normalized-offset storage, keyed by system identifier so every
/// hardware layout keeps its own arrangement per orientation.
+ (CGPoint)controlLayoutOffsetForSystem:(NSString *)system
                              controlID:(NSString *)controlID
                               portrait:(BOOL)portrait;
+ (void)setControlLayoutOffset:(CGPoint)offset
                     forSystem:(NSString *)system
                     controlID:(NSString *)controlID
                      portrait:(BOOL)portrait;
+ (void)resetControlLayoutForSystem:(NSString *)system portrait:(BOOL)portrait;
/// Resets every system (3DS + per-system), both orientations.
+ (void)resetAllControlLayouts;
+ (BOOL)hasCustomControlLayout;

/// Touch-button remapping. Slots are the physical on-screen
/// controls (@"A" ... @"SELECT", @"UP"/@"DOWN"/@"LEFT"/@"RIGHT"
/// for the d-pad directions); each slot sends one 3DS button, or
/// -1 for "no button" (disabled). Defaults are the identity map.
+ (NSArray<NSString *> *)touchButtonSlots;
+ (NSInteger)touchButtonForSlot:(NSString *)slot;
+ (void)setTouchButton:(NSInteger)button forSlot:(NSString *)slot;
+ (void)resetTouchButtonMap;
+ (BOOL)hasCustomTouchButtonMap;
/// Display name for a 3DS button value (MKButton or -1 = none).
+ (NSString *)nameForButton:(NSInteger)button;
/// Assignable 3DS buttons, in display order (excludes debug/gpio/
/// home/power, which have no on-screen or gamepad equivalent here).
+ (NSArray<NSNumber *> *)assignableButtons;

/// External gamepad remapping. Inputs are physical gamepad
/// controls (@"A" ... @"ZR", @"dpadUp"..., @"menu", @"options");
/// each sends one 3DS button or -1 for none. Defaults match the
/// printed labels (menu = START, options = SELECT). Several
/// inputs may send the same 3DS button.
+ (NSArray<NSString *> *)controllerInputs;
+ (NSInteger)controllerButtonForInput:(NSString *)input;
+ (void)setControllerButton:(NSInteger)button forInput:(NSString *)input;
+ (void)resetControllerButtonMap;
+ (BOOL)hasCustomControllerButtonMap;
/// Physical input currently sending this 3DS button, if any.
+ (nullable NSString *)controllerInputForButton:(NSInteger)button;
+ (NSString *)nameForControllerInput:(NSString *)input;
/// Swap left/right thumbsticks (Circle Pad <-> C-Stick).
+ (BOOL)controllerStickSwap;
+ (void)setControllerStickSwap:(BOOL)swap;

/// External display (HDMI/AirPlay) content: top screen only
/// (default) or both screens side by side.
+ (MKExternalDisplayMode)externalDisplayMode;
+ (void)setExternalDisplayMode:(MKExternalDisplayMode)mode;

@end

NS_ASSUME_NONNULL_END
