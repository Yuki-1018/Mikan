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
/// game. Software frames plus a GLES3 HW-render FBO (N64/PSP/GC/Wii).
/// PS2 (ARMSX2) reuses this host: its core options, disk control,
/// save states and DualShock 2 input are libretro-native, but its
/// Vulkan/GL presentation is refused here (no shared HW context), so
/// packaging is gated on a software/Metal presentation path in the
/// core (docs/PS2.md). Wii U is a direct core, not libretro.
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
/// Per-player input (player 0/1). Offline, a second local
/// controller drives player 1; in netplay the local player is
/// the host (0) or joiner (1) and every local source merges into
/// that player — the other port comes from the peer. Analog is
/// exchanged in netplay alongside the button mask.
- (void)setButton:(MKRetroButton)button pressed:(BOOL)pressed player:(NSInteger)player;
- (void)setAnalogX:(float)x y:(float)y rightStick:(BOOL)right player:(NSInteger)player;
/// Drop every held button/stick/pointer (disconnect, background).
- (void)clearAllInput;
- (void)clearInputForPlayer:(NSInteger)player;
/// Local player index in netplay (host 0, joiner 1); 0 offline.
@property (nonatomic, readonly) NSInteger localPlayerIndex;
/// Touchscreen pointer (DS): normalized -1..1 coordinates.
- (void)setPointerX:(float)x y:(float)y pressed:(BOOL)pressed;

- (BOOL)saveStateToSlot:(NSInteger)slot error:(NSError **)error;
- (BOOL)loadStateFromSlot:(NSInteger)slot error:(NSError **)error;
- (BOOL)stateExistsForSlot:(NSInteger)slot;
- (void)applyCheatCode:(NSString *)code enabled:(BOOL)enabled index:(NSUInteger)index;
- (void)resetGame;

/// Multi-disc (PS1/PS2/GC/Wii/FDS): number of discs the core reports
/// (0 when the core has no disk control), current index, and swap.
/// Works with .m3u playlists and single images alike.
@property (nonatomic, readonly) NSUInteger discCount;
@property (nonatomic, readonly) NSUInteger currentDisc;
- (BOOL)swapToDisc:(NSUInteger)index;

/// Rewind: ring buffer of serialized states captured every second
/// while enabled (memory-capped). Hold-to-rewind steps back through
/// it. Disabled during netplay (would desync the peer).
@property (nonatomic) BOOL rewindEnabled;
- (BOOL)rewindStep; // load the previous snapshot; NO when exhausted

/// Core option override (applied before load; also live where the
/// core polls GET_VARIABLE_UPDATE). Used for interpreter selection
/// and per-system max-performance defaults.
- (void)setCoreOption:(NSString *)value forKey:(NSString *)key;

/// Lockstep netplay (Mikan-to-Mikan input exchange; NOT RetroArch
/// protocol compatible): both sides run the same game locally and
/// exchange joypad masks + analog sticks every frame. Host is
/// Player 1, joiner is Player 2. Call before startWithError; a
/// handshake verifies protocol version, system, and game identity
/// (size + sampled hash) so mismatched peers fail instead of
/// silently desyncing. Only offered for systems with a real second
/// controller port and a plausibly deterministic interpreter core
/// (NES/SNES/N64/PS1); single-player systems (GB/GBC/GBA/DS/PSP),
/// GC/Wii (dual-core Dolphin, Wiimote IR), PS2 and Wii U are refused.
/// Returns NO with an error if the connection fails or times out.
+ (BOOL)netplaySupportedForSystemIdentifier:(NSString *)identifier;
- (BOOL)hostNetplayOnPort:(uint16_t)port error:(NSError **)error;
- (BOOL)joinNetplayAtHost:(NSString *)host port:(uint16_t)port error:(NSError **)error;
/// Cancel a pending host/join (safe from another thread) or drop an
/// established connection.
- (void)cancelNetplay;
@property (nonatomic, readonly) BOOL netplayActive;

@end

NS_ASSUME_NONNULL_END
