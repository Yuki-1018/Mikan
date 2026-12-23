#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

/// Posted on the main queue after a session fully stops (quit or
/// error). iCloud file sync defers while a game runs and uses this
/// to run once save files are quiescent.
extern NSString *const MKCoreDidStopNotification;

/// Button indices match Azahar's Settings::NativeButton order.
typedef NS_ENUM(NSInteger, MKButton) {
    MKButtonA = 0, MKButtonB, MKButtonX, MKButtonY,
    MKButtonUp, MKButtonDown, MKButtonLeft, MKButtonRight,
    MKButtonL, MKButtonR, MKButtonStart, MKButtonSelect,
    MKButtonDebug, MKButtonGpio14, MKButtonZL, MKButtonZR,
    MKButtonHome, MKButtonPower, MKButtonCount
};

/// What the external display (HDMI / AirPlay) shows. The device
/// always keeps both screens and the touch controls.
typedef NS_ENUM(NSInteger, MKExternalDisplayMode) {
    MKExternalDisplayModeTopScreen = 0,
    MKExternalDisplayModeBothScreens = 1,
};

typedef NS_ENUM(NSInteger, MKRoomState) {
    MKRoomStateIdle = 0, MKRoomStateHosting, MKRoomStateJoining, MKRoomStateJoined,
};

/// Save-state slot contents, validated from the .cst header before any
/// load is attempted (loading an empty/invalid slot must never reach
/// the core).
typedef NS_ENUM(NSInteger, MKStateSlotStatus) {
    MKStateSlotEmpty = 0, MKStateSlotReady, MKStateSlotInvalid,
};

/// Owns the Azahar core session: emulation thread, presentation thread,
/// input state, camera/mic/keyboard applets. No JIT anywhere: CPU is
/// FastInterp, shaders are SPIR-V compiled by MoltenVK/Metal.
@interface MKCoreSession : NSObject

+ (instancetype)sharedSession;

@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly) uint64_t titleID;
/// YES while the running session is the Artic system-file setup loader
/// or the installed HOME Menu. Auto-save / save states are off in both;
/// the frontend keeps the screen awake and warns before quitting.
@property (nonatomic, readonly) BOOL articSession;
@property (nonatomic, readonly) BOOL homeMenuSession;
/// Called on the main queue when the core stops with an error.
@property (nonatomic, copy, nullable) void (^onError)(NSString *message);
/// Non-fatal save-state failure (core ErrorSavestate): emulation keeps
/// running. Called on the main queue.
@property (nonatomic, copy, nullable) void (^onStateError)(NSString *message);
/// Software keyboard: present UI with the hint, call submit with the text
/// (nil = cancelled). Called on the main queue.
@property (nonatomic, copy, nullable) void (^onKeyboard)(NSString *hint,
                                                          void (^submit)(NSString *_Nullable text));

/// Starts emulation of the game file, presenting into the given Metal layer.
/// pixelSize is the layer's drawable size in pixels.
- (BOOL)startWithGameURL:(NSURL *)url
              metalLayer:(CAMetalLayer *)layer
               pixelSize:(CGSize)pixelSize
                   error:(NSString *_Nullable *_Nullable)error;
- (void)stop;

/// Boot a core path instead of a file: installed Home Menu NCCH path or an
/// articinio:// / articinin:// setup address (system files from own 3DS).
- (BOOL)startWithBootPath:(NSString *)path
               metalLayer:(CAMetalLayer *)layer
                pixelSize:(CGSize)pixelSize
                    error:(NSString *_Nullable *_Nullable)error;
/// Installed Home Menu path for region 0-6 (JPN/USA/EUR/AUS/CHN/KOR/TWN),
/// nil when system files for that region are not installed.
+ (nullable NSString *)homeMenuPathForRegion:(NSInteger)region;
/// Artic setup address for the user's own 3DS. new3DS=NO first (old), then YES.
/// The address must already be normalized (see below).
+ (nullable NSString *)articSetupPathForAddress:(NSString *)address new3DS:(BOOL)new3DS;
/// Normalize a user-typed host address: trims whitespace and strips any
/// scheme (http://, articinio://, ...), path/query and :port. Returns
/// nil unless what remains is a valid IPv4 address or hostname.
+ (nullable NSString *)normalizedHostAddress:(NSString *)raw;
/// Whether old/new system title sets are installed: @[old, new] NSNumber BOOLs.
/// Cached; call invalidateSystemTitlesCache after Artic setup / reset.
+ (NSArray<NSNumber *> *)systemTitlesInstalled;
+ (void)invalidateSystemTitlesCache;
/// YES when either online LLE toggle is on (Settings > Online). Save
/// states, auto-save and rewind are all unavailable in that mode.
+ (BOOL)onlineLLEEnabled;
/// System region for the core: -1 = auto (from game), 0-6 =
/// JPN/USA/EUR/AUS/CHN/KOR/TWN. Persisted; applies on next game start.
+ (NSInteger)systemRegion;
+ (void)setSystemRegion:(NSInteger)region;

/// Local-wireless multiplayer (Azahar Room, ENet). Username persists in
/// NSUserDefaults (MKRoomUsername); the default is unique per install
/// ("Mikan" + suffix from the Room console ID) so two Mikan users
/// do not collide by name. Valid names: 4-20 characters of letters,
/// digits, period, underscore, hyphen, space.
@property (nonatomic, readonly) MKRoomState roomState;
@property (nonatomic, readonly) NSInteger roomMemberCount;
/// Nicknames of the current Room participants (empty when idle).
@property (nonatomic, readonly) NSArray<NSString *> *roomParticipantNames;
+ (NSString *)roomUsername;
+ (BOOL)isValidRoomUsername:(NSString *)name;
/// NO (and nothing stored) when the name is invalid.
+ (BOOL)setRoomUsername:(NSString *)name;
+ (nullable NSString *)localIPAddress;
- (BOOL)hostRoomWithName:(NSString *)name
                password:(nullable NSString *)password
                    port:(uint16_t)port
              maxPlayers:(NSInteger)maxPlayers
                   error:(NSString *_Nullable *_Nullable)error;
- (BOOL)joinRoomAtAddress:(NSString *)address
                 password:(nullable NSString *)password
                     port:(uint16_t)port
                    error:(NSString *_Nullable *_Nullable)error;
- (void)leaveRoom;
- (void)setPaused:(BOOL)paused;
- (void)resizeToPixelSize:(CGSize)pixelSize portrait:(BOOL)portrait;
/// Exact screen placement (framebuffer pixels) via the core's custom
/// layout, so the frontend can keep controls in the margins around
/// the screens instead of overlaying them. Call before resize/start.
- (void)setScreenLayoutTopRect:(CGRect)topRect
                    bottomRect:(CGRect)bottomRect
                      portrait:(BOOL)portrait;

- (void)setButton:(MKButton)button pressed:(BOOL)pressed;
/// index 0 = Circle Pad, 1 = C-Stick. x/y in [-1, 1], y up.
- (void)setAnalog:(NSInteger)index x:(float)x y:(float)y;
/// accel in g, gyro in deg/s (device motion).
- (void)setMotionAccelX:(float)ax y:(float)ay z:(float)az
                  gyroX:(float)gx gyroY:(float)gy gyroZ:(float)gz;
/// Touch in framebuffer pixel coordinates of the current layout.
- (void)touchBeganAtPoint:(CGPoint)point;
- (void)touchMovedAtPoint:(CGPoint)point;
- (void)touchEnded;
/// Current framebuffer layout size in pixels (for touch mapping).
@property (nonatomic, readonly) CGSize framebufferSize;
/// Bottom-screen rect in framebuffer pixels (for touch hit-testing).
@property (nonatomic, readonly) CGRect bottomScreenRect;

/// Manual slots are 1-5. Auto save rotates through slots 6-10 (oldest
/// overwritten first), so it never touches a manual slot. Saving also
/// stores a screenshot thumbnail next to the state file once the core
/// confirms the write. Returns NO with a localized error when the
/// request is rejected up front (not running, another state operation
/// in flight, empty/invalid slot on load).
- (BOOL)saveStateSlot:(NSInteger)slot
                error:(NSString *_Nullable *_Nullable)error;
- (BOOL)loadStateSlot:(NSInteger)slot
                error:(NSString *_Nullable *_Nullable)error;
+ (NSArray<NSNumber *> *)manualStateSlotNumbers;
+ (NSArray<NSNumber *> *)autoStateSlotNumbers;
- (MKStateSlotStatus)stateSlotStatus:(NSInteger)slot;
- (nullable NSDate *)stateDateForSlot:(NSInteger)slot;
- (nullable UIImage *)stateThumbnailForSlot:(NSInteger)slot;
/// Rewind: while enabled in Settings, the emulation thread keeps a
/// ring buffer of save-state snapshots (core SaveStateBuffer) taken
/// every MKPrefs.rewindIntervalSeconds, covering up to
/// MKPrefs.rewindLengthSeconds and at most ~256 MB; oldest snapshots
/// drop first. rewindStep loads the newest snapshot and discards it
/// (and anything newer), so holding the rewind control steps further
/// back each time; new snapshots then record the new timeline.
/// Unavailable while online LLE is enabled, in a Room, or under the
/// Artic loader — save states do not work there, so none are taken.
@property (nonatomic, readonly) BOOL rewindSupported;
@property (nonatomic, readonly) BOOL rewindAvailable;
@property (nonatomic, readonly) NSInteger rewindSnapshotCount;
@property (nonatomic, readonly) NSTimeInterval rewindBufferedSeconds;
/// Step back one snapshot. NO when unavailable or another state
/// operation is in flight.
- (BOOL)rewindStep;
- (void)clearRewindBuffer;
/// Latest perf snapshot (updated ~2x/s): speed (1=full), gameFps,
/// frametimeMs, gpuMs, swapMs, factor (resolution multiplier).
@property (nonatomic, readonly) NSDictionary<NSString *, id> *perfStats;
/// 1 = normal speed; frame limit scales, audio stretching keeps pitch sane.
- (void)setSpeedMultiplier:(double)multiplier;
/// Each: @{name, enabled}. Empty until the game has booted.
- (NSArray<NSDictionary<NSString *, id> *> *)cheats;
- (void)setCheatEnabled:(BOOL)enabled atIndex:(NSInteger)index;
/// Equal-speed 60 FPS via a user-supplied code patch (MOD), e.g. the
/// Pokémon Ultra Sun v1.2 patch (00040000001B5000; no Ultra Moon
/// version exists). The patch itself is not bundled: the user imports
/// code.ips/code.bps (or a zip containing one) from the library
/// long-press menu; it lands in load/mods/<titleID>/exefs/, where the
/// core applies it at boot. Toggling renames the file, so it takes
/// effect on the next launch. hasSixtyFPSMod is YES when a patch file
/// (enabled or disabled) is present for the running title.
@property (nonatomic, readonly) BOOL hasSixtyFPSMod;
@property (nonatomic, readonly) BOOL sixtyFPSModEnabled;
/// NO (with a localized reason in error) when the rename fails; the
/// caller must not report success in that case.
- (BOOL)setSixtyFPSModEnabled:(BOOL)enabled
                        error:(NSString *_Nullable *_Nullable)error;
+ (BOOL)installModPatchAtURL:(NSURL *)url forTitleID:(uint64_t)titleID;
/// Any title's code patch (load/mods/<tid>/exefs/code.ips|code.bps,
/// or the .disabled forms). Toggling renames the file, effective next
/// launch, and removes a stale opposite-state/format twin first so
/// the rename cannot fail on a shadow file.
+ (BOOL)hasCodePatchForTitleID:(uint64_t)titleID enabled:(BOOL)enabled;
+ (BOOL)setCodePatchEnabled:(BOOL)enabled
                 forTitleID:(uint64_t)titleID
                      error:(NSString *_Nullable *_Nullable)error;
/// YES for Pokémon Ultra Sun when no update is installed: the known
/// 60 FPS patch targets update v1.2, and without an update it patches
/// the wrong code. Update versions are raw TMD values with no
/// reliable in-app decoding, so an installed-but-older update is not
/// flagged here.
+ (BOOL)needsUltraSunUpdateWarningForTitleID:(uint64_t)titleID;
/// Plan a full Azahar MOD import (code patch, romfs/romfs_ext layered
/// files, exheader, ExeFS overrides, custom textures, cheat file) from
/// a zip, or a single .ips/.bps. Returns @{files: {destRelativeToCoreDir:
/// NSData}, conflicts: [dest,...], skipped: [zipEntryPath,...]} or nil
/// when nothing recognized / embedded title ID mismatches. Nothing is
/// written yet.
+ (nullable NSDictionary<NSString *, id> *)modImportPlanAtURL:(NSURL *)url
                                                   forTitleID:(uint64_t)titleID;
/// Write a plan's files into the core user directory. Installing a
/// code patch removes every other patch variant (ips/bps x
/// enabled/disabled, exefs/ and mods-root) so no shadow file can keep
/// an old patch applying or block the enable/disable rename.
+ (BOOL)installModFiles:(NSDictionary<NSString *, NSData *> *)files;

/// External display via the core's secondary window (real dual
/// rendering: a second Vulkan present window on its own
/// CAMetalLayer, not screen mirroring). The secondary window
/// exists from Load() so connecting/disconnecting mid-game is a
/// layout-setting change; disabling stops presenting to it on the
/// next frame. Attach secondaryMetalLayer into the external
/// window before enabling, and detach only after disabling.
@property (nonatomic, readonly) CAMetalLayer *secondaryMetalLayer;
@property (nonatomic, readonly) BOOL externalDisplayActive;
- (void)setExternalDisplayEnabled:(BOOL)enabled
                        pixelSize:(CGSize)pixelSize
                             mode:(MKExternalDisplayMode)mode;
- (void)resizeExternalDisplayToPixelSize:(CGSize)pixelSize;

- (void)setSwapScreen:(BOOL)swap;
- (void)setSingleScreen:(BOOL)single;

/// Reload the core's AES/RSA/ECC keys from the current keys file
/// (imported copy copied to sysdata, manual sysdata file normalized).
/// Call after importing keys so they take effect without an app restart;
/// installCIAAtURL also reloads before installing.
+ (void)reloadAESKeys;

/// Install a CIA (game / update / DLC, encrypted with the user's keys or
/// decrypted) into the core SD card. Runs the install on a background
/// queue; progress (0..1) and completion are called on the main queue.
/// Completion message is always set: on success it names the installed
/// update/DLC version when known, on failure it is the specific reason
/// (missing key entries by name, decryption failure, signature/content
/// verification failure, invalid file). Updates and DLC land next to
/// the base game and are picked up automatically at boot.
+ (void)installCIAAtURL:(NSURL *)url
               progress:(nullable void (^)(double fraction))progress
             completion:(void (^)(BOOL success, NSString *_Nullable message))completion;

/// Title id / title without booting (0 / nil when unknown).
+ (uint64_t)titleIDForGameURL:(NSURL *)url;
/// Installed update/DLC status for a game: keys updateVersion (NSNumber,
/// absent if none), dlcCount, dlcVersion. Versions are raw TMD versions.
+ (NSDictionary<NSString *, id> *)installedContentInfoForTitleID:(uint64_t)titleID;
/// Captures the next rendered frame; completion on main queue.
- (void)captureScreenshotWithCompletion:(void (^)(UIImage *_Nullable))completion;
+ (nullable NSString *)titleForGameURL:(NSURL *)url;
/// 48x48 SMDH icon (nil when the file has none). Cached by the caller.
+ (nullable UIImage *)iconForGameURL:(NSURL *)url;
/// Publisher string from SMDH (nil when unknown).
+ (nullable NSString *)publisherForGameURL:(NSURL *)url;

@end

NS_ASSUME_NONNULL_END
