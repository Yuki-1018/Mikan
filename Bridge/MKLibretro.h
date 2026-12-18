#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@class MKSystem;

/// Joypad button indices (libretro RETRO_DEVICE_ID_JOYPAD_* order).
typedef NS_ENUM(NSInteger, MKRetroButton) {
    MKRetroButtonB = 0, MKRetroButtonY, MKRetroButtonSelect, MKRetroButtonStart,
    MKRetroButtonUp, MKRetroButtonDown, MKRetroButtonLeft, MKRetroButtonRight,
    MKRetroButtonA, MKRetroButtonX, MKRetroButtonL, MKRetroButtonR,
    MKRetroButtonL2, MKRetroButtonR2, MKRetroButtonL3, MKRetroButtonR3,
};

/// Host for one libretro core (embedded framework, dlopen'ed) running one
/// game. Software-rendered cores only for now; hardware-render cores
/// (N64/PSP/GC/Wii/PS2/Wii U) get a Metal/MoltenVK context in stage 2/3.
/// Handles: video frames (BGRA), audio (48 kHz resampled by the sink),
/// joypad + analog input, save RAM persistence, save states, cheats,
/// core options, and per-system save/state/system directories.
@interface MKLibretroSession : NSObject

@property (nonatomic, readonly) MKSystem *system;
@property (nonatomic, readonly) NSURL *gameURL;
@property (nonatomic, readonly) BOOL running;
@property (nonatomic, readonly) double framesPerSecond;
@property (nonatomic, readonly) double sampleRate;
@property (nonatomic, readonly) CGSize frameSize;
@property (nonatomic, readonly) double aspectRatio;

/// Called on the emulation thread with a BGRA frame (width*height*4).
@property (nonatomic, copy, nullable) void (^onFrame)(NSData *bgra, NSUInteger width, NSUInteger height);
/// Called on the emulation thread with interleaved int16 stereo samples.
@property (nonatomic, copy, nullable) void (^onAudio)(NSData *pcm16Stereo, NSUInteger frames);
@property (nonatomic, copy, nullable) void (^onError)(NSString *message);

- (instancetype)initWithSystem:(MKSystem *)system gameURL:(NSURL *)gameURL;
- (BOOL)startWithError:(NSError **)error;
- (void)stop;
@property (nonatomic) BOOL paused;
/// 1.0 = normal speed; the run loop paces by core FPS * speed.
@property (nonatomic) double speedMultiplier;

- (void)setButton:(MKRetroButton)button pressed:(BOOL)pressed;
- (void)setAnalogX:(float)x y:(float)y rightStick:(BOOL)right;
/// Touchscreen pointer (DS): normalized -1..1 coordinates.
- (void)setPointerX:(float)x y:(float)y pressed:(BOOL)pressed;

- (BOOL)saveStateToSlot:(NSInteger)slot error:(NSError **)error;
- (BOOL)loadStateFromSlot:(NSInteger)slot error:(NSError **)error;
- (BOOL)stateExistsForSlot:(NSInteger)slot;
- (void)applyCheatCode:(NSString *)code enabled:(BOOL)enabled index:(NSUInteger)index;
- (void)resetGame;

/// Lockstep netplay (RetroArch-style input exchange): both sides run the
/// same game locally and exchange joypad masks every frame, so Player 2+
/// can join online. Host is Player 1, joiner is Player 2. Call before
/// startWithError. Returns NO with an error if the connection fails.
- (BOOL)hostNetplayOnPort:(uint16_t)port error:(NSError **)error;
- (BOOL)joinNetplayAtHost:(NSString *)host port:(uint16_t)port error:(NSError **)error;
@property (nonatomic, readonly) BOOL netplayActive;

@end

NS_ASSUME_NONNULL_END
