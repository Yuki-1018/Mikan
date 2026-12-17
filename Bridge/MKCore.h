#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

/// Button indices match Azahar's Settings::NativeButton order.
typedef NS_ENUM(NSInteger, MKButton) {
    MKButtonA = 0, MKButtonB, MKButtonX, MKButtonY,
    MKButtonUp, MKButtonDown, MKButtonLeft, MKButtonRight,
    MKButtonL, MKButtonR, MKButtonStart, MKButtonSelect,
    MKButtonDebug, MKButtonGpio14, MKButtonZL, MKButtonZR,
    MKButtonHome, MKButtonPower, MKButtonCount
};

typedef NS_ENUM(NSInteger, MKRoomState) {
    MKRoomStateIdle = 0, MKRoomStateHosting, MKRoomStateJoining, MKRoomStateJoined,
};

/// Owns the Azahar core session: emulation thread, presentation thread,
/// input state, camera/mic/keyboard applets. No JIT anywhere: CPU is
/// FastInterp, shaders are SPIR-V compiled by MoltenVK/Metal.
@interface MKCoreSession : NSObject

+ (instancetype)sharedSession;

@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly) uint64_t titleID;
/// Called on the main queue when the core stops with an error.
@property (nonatomic, copy, nullable) void (^onError)(NSString *message);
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
+ (NSString *)articSetupPathForAddress:(NSString *)address new3DS:(BOOL)new3DS;
/// Whether old/new system title sets are installed: @[old, new] NSNumber BOOLs.
+ (NSArray<NSNumber *> *)systemTitlesInstalled;

/// Local-wireless multiplayer (Azahar Room, ENet). Username persists in
/// NSUserDefaults (MKRoomUsername), default "Mikan3D".
@property (nonatomic, readonly) MKRoomState roomState;
@property (nonatomic, readonly) NSInteger roomMemberCount;
+ (NSString *)roomUsername;
+ (void)setRoomUsername:(NSString *)name;
+ (nullable NSString *)localIPAddress;
- (BOOL)hostRoomWithName:(NSString *)name
                    port:(uint16_t)port
              maxPlayers:(NSInteger)maxPlayers
                   error:(NSString *_Nullable *_Nullable)error;
- (BOOL)joinRoomAtAddress:(NSString *)address
                     port:(uint16_t)port
                    error:(NSString *_Nullable *_Nullable)error;
- (void)leaveRoom;
- (void)setPaused:(BOOL)paused;
- (void)resizeToPixelSize:(CGSize)pixelSize portrait:(BOOL)portrait;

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

- (void)saveStateSlot:(NSInteger)slot;
/// Auto state save lives in its own slot (10), separate from manual 1-5.
@property (nonatomic, readonly) BOOL hasAutoState;
@property (nonatomic, readonly, nullable) NSDate *autoStateDate;
- (void)loadAutoState;
/// 1 = normal speed; frame limit scales, audio stretching keeps pitch sane.
- (void)setSpeedMultiplier:(double)multiplier;
- (void)loadStateSlot:(NSInteger)slot;
/// Each: @{name, enabled}. Empty until the game has booted.
- (NSArray<NSDictionary<NSString *, id> *> *)cheats;
- (void)setCheatEnabled:(BOOL)enabled atIndex:(NSInteger)index;

- (void)setSwapScreen:(BOOL)swap;
- (void)setSingleScreen:(BOOL)single;

/// Install a CIA (game / update / DLC) into the core SD card. Runs the
/// install on a background queue; progress (0..1) and completion are
/// called on the main queue. Updates and DLC land next to the base game
/// and are picked up automatically at boot.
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
