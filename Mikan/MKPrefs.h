#import <UIKit/UIKit.h>
#import "MKCore.h"
#import "MKLibretro.h"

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

/// External gamepad remapping (3DS wrappers over the generic
/// per-system input map below). Inputs are physical gamepad
/// controls; each sends one target button or -1 for none.
/// Several inputs may send the same target.
+ (NSArray<NSString *> *)controllerInputs;
+ (NSInteger)controllerButtonForInput:(NSString *)input;
+ (void)setControllerButton:(NSInteger)button forInput:(NSString *)input;
+ (void)resetControllerButtonMap;
+ (BOOL)hasCustomControllerButtonMap;
+ (nullable NSString *)controllerInputForButton:(NSInteger)button;
+ (NSString *)nameForControllerInput:(NSString *)input;
+ (BOOL)controllerStickSwap;
+ (void)setControllerStickSwap:(BOOL)swap;

/// Generic per-system input mapping, shared by every play screen.
/// System identifiers are MKSystem identifiers (@"3ds", @"gba",
/// @"wiiu", ...). Target values are in the backend's own button
/// space: MKButton (3DS), MKRetroButton (libretro), or the Wii U
/// virtual-GamePad bit number. Only targets the system actually
/// has are listed, so the mapping UI never offers a dead button.
/// Controller inputs are physical control IDs (@"A", @"ZL",
/// @"dpadUp", @"menu", @"L3", @"leftStickUp", ...); keyboard
/// inputs are HID usage codes as decimal strings (@"27" = X key),
/// which is what UIKey.keyCode reports, so held keys (not just
/// key-down pulses) can be tracked. Storage is sparse overrides
/// in NSUserDefaults under MKInputMap.<system>.<kind>; legacy
/// 3DS/retro keys are read as a fallback and migrated on write.
typedef NS_ENUM(NSInteger, MKInputKind) {
    MKInputKindController = 0,
    MKInputKindKeyboard,
};
+ (NSArray<NSNumber *> *)inputTargetsForSystem:(NSString *)system;
+ (NSString *)nameForInputTarget:(NSInteger)target system:(NSString *)system;
+ (NSArray<NSString *> *)physicalInputsForKind:(MKInputKind)kind;
+ (NSInteger)targetForInput:(NSString *)input
                     system:(NSString *)system
                       kind:(MKInputKind)kind;
+ (void)setTarget:(NSInteger)target
         forInput:(NSString *)input
           system:(NSString *)system
             kind:(MKInputKind)kind;
/// First physical input currently sending this target, if any.
+ (nullable NSString *)inputForTarget:(NSInteger)target
                               system:(NSString *)system
                                 kind:(MKInputKind)kind;
/// Every physical input currently sending this target.
+ (NSArray<NSString *> *)inputsForTarget:(NSInteger)target
                                  system:(NSString *)system
                                    kind:(MKInputKind)kind;
+ (NSString *)nameForPhysicalInput:(NSString *)input kind:(MKInputKind)kind;
+ (void)resetInputMapForSystem:(NSString *)system kind:(MKInputKind)kind;
/// On-screen touch remapping for libretro/Wii U systems: the
/// touch slot is identified by its default target value; it
/// sends the chosen target or -1. (3DS touch slots keep their
/// named-slot API above.)
+ (NSArray<NSNumber *> *)touchSlotsForSystem:(NSString *)system;
+ (NSInteger)touchTargetForSlot:(NSInteger)slot system:(NSString *)system;
+ (void)setTouchTarget:(NSInteger)target
               forSlot:(NSInteger)slot
                system:(NSString *)system;
+ (void)resetTouchMapForSystem:(NSString *)system;
+ (BOOL)hasCustomInputMapForSystem:(NSString *)system kind:(MKInputKind)kind;
/// Swap left/right thumbsticks for this system.
+ (BOOL)stickSwapForSystem:(NSString *)system;
+ (void)setStickSwap:(BOOL)swap forSystem:(NSString *)system;
+ (BOOL)systemHasAnalogSticks:(NSString *)system;
/// Japan/overseas confirm-button layout: swaps A<->B (and X<->Y
/// where those labels exist) for external controller + keyboard;
/// the libretro touch layout follows it too, as before. Not
/// offered on PlayStation systems (use remapping for \u25cb/\u00d7).
+ (BOOL)swapABForSystem:(NSString *)system;
+ (void)setSwapAB:(BOOL)swap forSystem:(NSString *)system;
+ (BOOL)systemSupportsSwapAB:(NSString *)system;
/// Target after applying the JP/US swap (identity when off).
+ (NSInteger)swappedTarget:(NSInteger)target system:(NSString *)system;

/// External display (HDMI/AirPlay) content: top screen only
/// (default) or both screens side by side.
+ (MKExternalDisplayMode)externalDisplayMode;
+ (void)setExternalDisplayMode:(MKExternalDisplayMode)mode;

@end

NS_ASSUME_NONNULL_END
