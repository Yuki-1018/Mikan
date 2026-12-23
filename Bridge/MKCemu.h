#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Direct bridge to the optional MeloCafe (Cemu fork, MPL-2.0) Wii U core,
/// shipped as the embedded `melocafe` framework when built with
/// MIKAN_BUILD_WIIU=1 (see scripts/build-cores.sh). The framework is
/// dlopen'ed, like the libretro cores, so a build without it simply has
/// no Wii U system registered.
///
/// Interpreter only: this bridge never resolves or calls the core's JIT
/// entry point, forces interpreter mode before launch, and the core is
/// patched at build time (patches/melocafe/) to remove the PPC
/// recompiler sources entirely. CI audits the binary for JIT symbols.
///
/// User data lives in Documents/Systems/wiiu/ (mlc01 saves/updates/DLC,
/// graphicPacks, and the user-supplied keys.txt). Nothing copyrighted is
/// bundled; no keys, firmware, or games ship with Mikan.
@interface MKCemuSession : NSObject

/// YES when the melocafe framework is present in the bundle.
+ (BOOL)coreAvailable;
/// Documents/Systems/wiiu, created on demand (with a README).
+ (NSURL *)userDataDirectory;

- (instancetype)initWithGameURL:(NSURL *)gameURL;

/// Attach the TV and GamePad render views (each must be backed by a
/// CAMetalLayer; the core renders into them directly), load the title,
/// and start emulation on a background thread. Returns NO with an error
/// when the framework/symbols are missing or the title cannot load
/// (e.g. encrypted title without the user's keys.txt).
- (BOOL)startWithMainView:(UIView *)mainView
                  padView:(UIView *)padView
                   window:(nullable UIWindow *)window
                    error:(NSError *_Nullable *_Nullable)error;

/// Forward a GamePad touch (point in padView coordinates).
- (void)setPadTouchPoint:(CGPoint)point down:(BOOL)down;
/// Tell the core which outputs are visible and which is primary.
- (void)setVisibleTV:(BOOL)tv pad:(BOOL)pad drcPrimary:(BOOL)drcPrimary;
/// Notify the core that the render views changed size.
- (void)updateViewSizes;

/// Virtual GamePad state from the touch layout. Button bits follow the
/// core's controller bridge: A0 B1 X2 Y3 L4 R5 ZL6 ZR7 -8 +9 L3 10 R3 11
/// D-pad up16 down17 left18 right19. Sticks are -1...1 (y up).
- (void)setVirtualButton:(NSInteger)bit pressed:(BOOL)pressed;
- (void)setVirtualLeftStick:(CGPoint)stick rightStick:(CGPoint)rightStick;
/// Hardware-keyboard GamePad buttons (same bit space), merged
/// into the virtual GamePad. External pads are polled live and
/// remapped per MKPrefs (system @"wiiu"); pads connecting or
/// disconnecting mid-game are registered/unregistered with the
/// core in connect order after the virtual GamePad.
- (void)setKeyboardButton:(NSInteger)bit pressed:(BOOL)pressed;
/// Drop virtual + keyboard held state (disconnect/background).
- (void)clearVirtualInput;
/// While suspended (mapping screen), every source polls as
/// neutral so assignment presses do not drive the game. The
/// core has no pause API, so this is input-only.
- (void)setInputSuspended:(BOOL)suspended;

/// Shut the core down. Cemu cannot reliably restart in-process after
/// shutdown; quitting a Wii U title may require relaunching Mikan
/// before starting another one (the load error says so if it happens).
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
