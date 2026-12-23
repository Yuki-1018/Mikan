#import "MKLibretro.h"
#import "MKSystem.h"
#import "MKLibrary.h"
#include <dlfcn.h>
#include <atomic>
#include <cstring>
#include <string>
#include <thread>
#include <vector>
#include <sys/socket.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <unistd.h>
#include <fcntl.h>
#include <cerrno>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES3/gl.h>
#import <dlfcn.h>

// Minimal libretro ABI declarations (the API is a stable C interface;
// only the entry points and structs this host uses are declared).
struct retro_game_info { const char *path; const void *data; size_t size; const char *meta; };
struct retro_system_info { const char *library_name; const char *library_version;
                           const char *valid_extensions; bool need_fullpath; bool block_extract; };
struct retro_game_geometry { unsigned base_width, base_height, max_width, max_height; float aspect_ratio; };
struct retro_system_timing { double fps; double sample_rate; };
struct retro_system_av_info { struct retro_game_geometry geometry; struct retro_system_timing timing; };
struct retro_variable { const char *key; const char *value; };
struct retro_log_callback { void (*log)(int level, const char *fmt, ...); };
struct retro_input_descriptor { unsigned port, device, index, id; const char *description; };
typedef bool (*retro_environment_t)(unsigned cmd, void *data);
typedef void (*retro_video_refresh_t)(const void *data, unsigned width, unsigned height, size_t pitch);
typedef void (*retro_audio_sample_t)(int16_t left, int16_t right);
typedef size_t (*retro_audio_sample_batch_t)(const int16_t *data, size_t frames);
typedef void (*retro_input_poll_t)(void);
typedef int16_t (*retro_input_state_t)(unsigned port, unsigned device, unsigned index, unsigned id);

enum {
    RETRO_ENVIRONMENT_GET_OVERSCAN = 2,
    RETRO_ENVIRONMENT_GET_CAN_DUPE = 3,
    RETRO_ENVIRONMENT_SET_MESSAGE = 6,
    RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY = 9,
    RETRO_ENVIRONMENT_SET_PIXEL_FORMAT = 10,
    RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS = 11,
    RETRO_ENVIRONMENT_SET_KEYBOARD_CALLBACK = 12,
    RETRO_ENVIRONMENT_SET_DISK_CONTROL_INTERFACE = 13,
    RETRO_ENVIRONMENT_SET_HW_RENDER = 14,
    RETRO_ENVIRONMENT_GET_VARIABLE = 15,
    RETRO_ENVIRONMENT_SET_VARIABLES = 16,
    RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE = 17,
    RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME = 18,
    RETRO_ENVIRONMENT_GET_LIBRETRO_PATH = 19,
    RETRO_ENVIRONMENT_SET_FRAME_TIME_CALLBACK = 21,
    RETRO_ENVIRONMENT_SET_AUDIO_CALLBACK = 22,
    RETRO_ENVIRONMENT_GET_RUMBLE_INTERFACE = 23,
    RETRO_ENVIRONMENT_GET_INPUT_DEVICE_CAPABILITIES = 24,
    RETRO_ENVIRONMENT_GET_SENSOR_INTERFACE = 25,
    RETRO_ENVIRONMENT_GET_CAMERA_INTERFACE = 26,
    RETRO_ENVIRONMENT_GET_LOG_INTERFACE = 27,
    RETRO_ENVIRONMENT_GET_PERF_INTERFACE = 28,
    RETRO_ENVIRONMENT_GET_LOCATION_INTERFACE = 29,
    RETRO_ENVIRONMENT_GET_CORE_ASSETS_DIRECTORY = 30,
    RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY = 31,
    RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO = 32,
    RETRO_ENVIRONMENT_SET_PROC_ADDRESS_CALLBACK = 33,
    RETRO_ENVIRONMENT_SET_SUBSYSTEM_INFO = 34,
    RETRO_ENVIRONMENT_SET_CONTROLLER_INFO = 35,
    RETRO_ENVIRONMENT_SET_MEMORY_MAPS = 36,
    RETRO_ENVIRONMENT_SET_GEOMETRY = 37,
    RETRO_ENVIRONMENT_GET_USERNAME = 38,
    RETRO_ENVIRONMENT_GET_LANGUAGE = 39,
    RETRO_ENVIRONMENT_GET_CURRENT_SOFTWARE_FRAMEBUFFER = 40,
    RETRO_ENVIRONMENT_GET_HW_RENDER_INTERFACE = 41,
    RETRO_ENVIRONMENT_SET_SUPPORT_ACHIEVEMENTS = 42,
    RETRO_ENVIRONMENT_SET_HW_RENDER_CONTEXT_NEGOTIATION_INTERFACE = 43,
    RETRO_ENVIRONMENT_SET_SERIALIZATION_QUIRKS = 44,
    RETRO_ENVIRONMENT_SET_HW_SHARED_CONTEXT = 44 + 1,
    RETRO_ENVIRONMENT_GET_VFS_INTERFACE = 45,
    RETRO_ENVIRONMENT_GET_LED_INTERFACE = 46,
    RETRO_ENVIRONMENT_GET_AUDIO_VIDEO_ENABLE = 47,
    RETRO_ENVIRONMENT_GET_MIDI_INTERFACE = 48,
    RETRO_ENVIRONMENT_GET_FASTFORWARDING = 49,
    RETRO_ENVIRONMENT_GET_TARGET_REFRESH_RATE = 50,
    RETRO_ENVIRONMENT_GET_INPUT_BITMASKS = 51,
    RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION = 52,
    RETRO_ENVIRONMENT_SET_CORE_OPTIONS = 53,
    RETRO_ENVIRONMENT_SET_CORE_OPTIONS_INTL = 54,
    RETRO_ENVIRONMENT_SET_CORE_OPTIONS_DISPLAY = 55,
    RETRO_ENVIRONMENT_GET_PREFERRED_HW_RENDER = 56,
    RETRO_ENVIRONMENT_GET_DISK_CONTROL_INTERFACE_VERSION = 57,
    RETRO_ENVIRONMENT_SET_DISK_CONTROL_EXT_INTERFACE = 58,
    RETRO_ENVIRONMENT_GET_MESSAGE_INTERFACE_VERSION = 59,
    RETRO_ENVIRONMENT_SET_MESSAGE_EXT = 60,
    RETRO_ENVIRONMENT_GET_INPUT_MAX_USERS = 61,
    RETRO_ENVIRONMENT_SET_AUDIO_BUFFER_STATUS_CALLBACK = 62,
    RETRO_ENVIRONMENT_SET_MINIMUM_AUDIO_LATENCY = 63,
    RETRO_ENVIRONMENT_SET_FASTFORWARDING_OVERRIDE = 64,
    RETRO_ENVIRONMENT_SET_CONTENT_INFO_OVERRIDE = 65,
    RETRO_ENVIRONMENT_GET_GAME_INFO_EXT = 66,
    RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2 = 67,
    RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2_INTL = 68,
    RETRO_ENVIRONMENT_SET_CORE_OPTIONS_UPDATE_DISPLAY_CALLBACK = 69,
    RETRO_ENVIRONMENT_SET_VARIABLE = 70,
    RETRO_ENVIRONMENT_GET_THROTTLE_STATE = 71,
    RETRO_ENVIRONMENT_GET_SAVESTATE_CONTEXT = 72,
    RETRO_ENVIRONMENT_GET_HW_RENDER_CONTEXT_NEGOTIATION_INTERFACE_SUPPORT = 73,
    RETRO_ENVIRONMENT_GET_JIT_CAPABLE = 74,
    RETRO_ENVIRONMENT_GET_MICROPHONE_INTERFACE = 75,
    RETRO_ENVIRONMENT_SET_NETPACKET_INTERFACE = 76,
    RETRO_ENVIRONMENT_GET_PLAYLIST_DIRECTORY = 77,
    RETRO_ENVIRONMENT_GET_FILE_BROWSER_START_DIRECTORY = 78,
    RETRO_ENVIRONMENT_GET_TARGET_SAMPLE_RATE = 79,
};
enum { RETRO_HW_CONTEXT_NONE = 0, RETRO_HW_CONTEXT_OPENGL = 1,
       RETRO_HW_CONTEXT_OPENGLES2 = 2, RETRO_HW_CONTEXT_OPENGL_CORE = 3,
       RETRO_HW_CONTEXT_OPENGLES3 = 4, RETRO_HW_CONTEXT_OPENGLES_VERSION = 5,
       RETRO_HW_CONTEXT_VULKAN = 6 };
typedef void (*retro_hw_context_reset_t)(void);
typedef uintptr_t (*retro_hw_get_current_framebuffer_t)(void);
typedef void *(*retro_hw_get_proc_address_t)(const char *sym);
struct retro_hw_render_callback {
    int context_type;
    retro_hw_context_reset_t context_reset;
    retro_hw_get_current_framebuffer_t get_current_framebuffer;
    retro_hw_get_proc_address_t get_proc_address;
    bool depth;
    bool stencil;
    bool bottom_left_origin;
    unsigned version_major;
    unsigned version_minor;
    bool cache_context;
    retro_hw_context_reset_t context_destroy;
    bool debug_context;
};
struct retro_disk_control_callback {
    bool (*set_eject_state)(bool ejected);
    bool (*get_eject_state)(void);
    unsigned (*get_image_index)(void);
    bool (*set_image_index)(unsigned index);
    unsigned (*get_num_images)(void);
    bool (*replace_image_index)(unsigned index, const struct retro_game_info *info);
    bool (*add_image_index)(void);
};
struct retro_disk_control_ext_callback {
    bool (*set_eject_state)(bool ejected);
    bool (*get_eject_state)(void);
    unsigned (*get_image_index)(void);
    bool (*set_image_index)(unsigned index);
    unsigned (*get_num_images)(void);
    bool (*replace_image_index)(unsigned index, const struct retro_game_info *info);
    bool (*add_image_index)(void);
    bool (*set_initial_image)(unsigned index, const char *path);
    bool (*get_image_path)(unsigned index, char *path, size_t len);
    bool (*get_image_label)(unsigned index, char *label, size_t len);
};
enum { RETRO_PIXEL_FORMAT_0RGB1555 = 0, RETRO_PIXEL_FORMAT_XRGB8888 = 1,
       RETRO_PIXEL_FORMAT_RGB565 = 2 };
enum { RETRO_DEVICE_JOYPAD = 1, RETRO_DEVICE_ANALOG = 5, RETRO_DEVICE_POINTER = 6 };
enum { RETRO_MEMORY_SAVE_RAM = 0, RETRO_MEMORY_RTC = 1 };

namespace {
struct CoreAPI {
    void *handle = nullptr;
    void (*set_environment)(retro_environment_t) = nullptr;
    void (*set_video_refresh)(retro_video_refresh_t) = nullptr;
    void (*set_audio_sample)(retro_audio_sample_t) = nullptr;
    void (*set_audio_sample_batch)(retro_audio_sample_batch_t) = nullptr;
    void (*set_input_poll)(retro_input_poll_t) = nullptr;
    void (*set_input_state)(retro_input_state_t) = nullptr;
    void (*init)() = nullptr;
    void (*deinit)() = nullptr;
    unsigned (*api_version)() = nullptr;
    void (*get_system_info)(retro_system_info *) = nullptr;
    void (*get_system_av_info)(retro_system_av_info *) = nullptr;
    void (*set_controller_port_device)(unsigned, unsigned) = nullptr;
    void (*reset)() = nullptr;
    void (*run)() = nullptr;
    size_t (*serialize_size)() = nullptr;
    bool (*serialize)(void *, size_t) = nullptr;
    bool (*unserialize)(const void *, size_t) = nullptr;
    void (*cheat_reset)() = nullptr;
    void (*cheat_set)(unsigned, bool, const char *) = nullptr;
    bool (*load_game)(const retro_game_info *) = nullptr;
    void (*unload_game)() = nullptr;
    unsigned (*get_region)() = nullptr;
    void *(*get_memory_data)(unsigned) = nullptr;
    size_t (*get_memory_size)(unsigned) = nullptr;
};
template <typename T> bool sym(void *h, const char *name, T &out) {
    out = reinterpret_cast<T>(dlsym(h, name));
    return out != nullptr;
}
} // namespace

static MKLibretroSession *g_activeSession = nil;

@interface MKLibretroSession () {
    CoreAPI _api;
    std::thread _thread;
    std::atomic<bool> _stop;
    std::atomic<bool> _paused;
    std::atomic<double> _speed;
    std::atomic<uint32_t> _buttons[2];
    std::atomic<int16_t> _analog[2][4];
    std::atomic<int16_t> _remoteAnalog[4];
    std::atomic<int16_t> _pointer[2];
    std::atomic<bool> _pointerPressed;
    int _pixelFormat;
    std::string _systemDir, _saveDir, _corePath;
    NSData *_gameData;
    NSMutableDictionary<NSString *, NSString *> *_options;
    NSLock *_coreLock; // serializes core calls vs the run loop
    int _netSocket;
    std::atomic<int> _netListener;
    std::atomic<bool> _netplayCancelled;
    BOOL _netplayHost;
    std::atomic<uint32_t> _remoteButtons;
    EAGLContext *_glContext;
    GLuint _glFramebuffer, _glColorTexture, _glDepthRenderbuffer;
    unsigned _glWidth, _glHeight;
    BOOL _hwRender;
    BOOL _hwBottomLeftOrigin;
    retro_hw_render_callback _hwCallback;
    retro_disk_control_callback _diskControl;
    BOOL _hasDiskControl;
    NSMutableArray<NSData *> *_rewindBuffer;
    BOOL _rewindEnabled;
    int _rewindCounter;
}
- (BOOL)environment:(unsigned)cmd data:(void *)data;
- (void)videoRefresh:(const void *)data width:(unsigned)w height:(unsigned)h pitch:(size_t)pitch;
- (void)audioBatch:(const int16_t *)data frames:(size_t)frames;
- (int16_t)inputStatePort:(unsigned)port device:(unsigned)device index:(unsigned)index id:(unsigned)id;
- (NSURL *)systemDirectoryURL;
- (NSURL *)saveRAMURL;
- (NSURL *)stateURLForSlot:(NSInteger)slot;
- (void)persistSaveRAM;
- (uintptr_t)currentFramebuffer;
- (void)ensureGLFramebufferWidth:(unsigned)w height:(unsigned)h;
- (void)applyDefaultCoreOptions;
- (void)applyOnlineCoreOptions;
- (BOOL)netplayHandshake:(NSError **)error;
- (void)restoreSaveRAM;
@end

static bool envTrampoline(unsigned cmd, void *data) {
    return [g_activeSession environment:cmd data:data];
}
static void videoTrampoline(const void *d, unsigned w, unsigned h, size_t p) {
    [g_activeSession videoRefresh:d width:w height:h pitch:p];
}
static void audioSampleTrampoline(int16_t l, int16_t r) {
    int16_t frame[2] = {l, r};
    [g_activeSession audioBatch:frame frames:1];
}
static size_t audioBatchTrampoline(const int16_t *d, size_t frames) {
    [g_activeSession audioBatch:d frames:frames];
    return frames;
}
static void inputPollTrampoline(void) {}
static int16_t inputStateTrampoline(unsigned port, unsigned device, unsigned index, unsigned id) {
    return [g_activeSession inputStatePort:port device:device index:index id:id];
}
static void logTrampoline(int, const char *, ...) {}

@implementation MKLibretroSession

- (instancetype)initWithSystem:(MKSystem *)system gameURL:(NSURL *)gameURL {
    if (self = [super init]) {
        _system = system;
        _gameURL = gameURL;
        _pixelFormat = RETRO_PIXEL_FORMAT_0RGB1555;
        _coreLock = [NSLock new];
        _options = [NSMutableDictionary dictionary];
        _stop = false; _paused = false; _speed = 1.0;
        _buttons[0] = 0; _buttons[1] = 0;
        _netSocket = -1; _netListener = -1; _netplayCancelled = false;
        _remoteButtons = 0;
        _rewindBuffer = [NSMutableArray array];
        for (int p = 0; p < 2; p++)
            for (int i = 0; i < 4; i++) _analog[p][i] = 0;
        for (int i = 0; i < 4; i++) _remoteAnalog[i] = 0;
        _pointer[0] = 0; _pointer[1] = 0; _pointerPressed = false;
        _framesPerSecond = 60.0;
        _sampleRate = 48000.0;
        _aspectRatio = 4.0 / 3.0;
    }
    return self;
}

- (NSURL *)systemDirectoryURL {
    NSURL *base = [MKLibrary.sharedLibrary.documentsDirectory
        URLByAppendingPathComponent:@"Systems" isDirectory:YES];
    NSURL *dir = [base URLByAppendingPathComponent:self.system.identifier isDirectory:YES];
    for (NSString *sub in @[@"", @"saves", @"states", @"system"]) {
        NSURL *u = sub.length ? [dir URLByAppendingPathComponent:sub isDirectory:YES] : dir;
        [NSFileManager.defaultManager createDirectoryAtURL:u
                               withIntermediateDirectories:YES attributes:nil error:nil];
    }
    if (self.system.isPS2) {
        // ARMSX2 (pcsx2-libretro) roots everything under
        // <system dir>/pcsx2/: bios/ (user-supplied PS2 BIOS dump,
        // required), resources/ (GameIndex.yaml + shaders from a
        // matching ARMSX2 build, required unless embedded at build
        // time), memcards/ (Mcd001.ps2/Mcd002.ps2, core-managed),
        // cheats/ (.pnach files; retro_cheat_set is a no-op upstream),
        // inis/ (core settings). Create the layout up front so the
        // user can place files via Files app before first boot.
        NSURL *pcsx2 = [[dir URLByAppendingPathComponent:@"system" isDirectory:YES]
            URLByAppendingPathComponent:@"pcsx2" isDirectory:YES];
        for (NSString *sub in @[@"bios", @"resources", @"memcards", @"cheats", @"inis"]) {
            [NSFileManager.defaultManager
                createDirectoryAtURL:[pcsx2 URLByAppendingPathComponent:sub isDirectory:YES]
                withIntermediateDirectories:YES attributes:nil error:nil];
        }
        NSURL *readme = [pcsx2 URLByAppendingPathComponent:@"README.txt"];
        if (![NSFileManager.defaultManager fileExistsAtPath:readme.path]) {
            [@"PlayStation 2 (ARMSX2, experimental, interpreter only)\n"
             @"\n"
             @"Mikan includes no BIOS, games, or copyrighted files.\n"
             @"Place your own files here:\n"
             @"  bios/      PS2 BIOS dump from your own console (required)\n"
             @"  resources/ GameIndex.yaml and shaders from a matching\n"
             @"             ARMSX2 build (required unless embedded)\n"
             @"  memcards/  memory cards (Mcd001.ps2 / Mcd002.ps2),\n"
             @"             created and managed by the core\n"
             @"  cheats/    .pnach cheat files for the running game\n"
             @"  inis/      core settings (managed by the core)\n"
                writeToURL:readme atomically:YES
                  encoding:NSUTF8StringEncoding error:nil];
        }
    }
    return dir;
}
- (NSString *)gameBaseName {
    return self.gameURL.lastPathComponent.stringByDeletingPathExtension;
}
- (NSURL *)saveRAMURL {
    return [[self.systemDirectoryURL URLByAppendingPathComponent:@"saves" isDirectory:YES]
        URLByAppendingPathComponent:[self.gameBaseName stringByAppendingPathExtension:@"srm"]];
}
- (NSURL *)stateURLForSlot:(NSInteger)slot {
    NSString *name = [NSString stringWithFormat:@"%@.%ld.state", self.gameBaseName, (long)slot];
    return [[self.systemDirectoryURL URLByAppendingPathComponent:@"states" isDirectory:YES]
        URLByAppendingPathComponent:name];
}

- (BOOL)startWithError:(NSError **)error {
    NSString *coreName = self.system.coreFrameworkName;
    NSURL *frameworks = [NSBundle.mainBundle.privateFrameworksURL
        URLByAppendingPathComponent:[coreName stringByAppendingPathExtension:@"framework"]
                        isDirectory:YES];
    NSURL *binary = [frameworks URLByAppendingPathComponent:coreName];
    _corePath = binary.path.UTF8String;
    _api.handle = dlopen(binary.path.UTF8String, RTLD_NOW | RTLD_LOCAL);
    if (!_api.handle) {
        if (error) *error = [NSError errorWithDomain:@"MKLibretro" code:1 userInfo:@{
            NSLocalizedDescriptionKey: [NSString stringWithUTF8String:dlerror() ?: "dlopen failed"]}];
        return NO;
    }
    bool ok = true;
    ok &= sym(_api.handle, "retro_set_environment", _api.set_environment);
    ok &= sym(_api.handle, "retro_set_video_refresh", _api.set_video_refresh);
    ok &= sym(_api.handle, "retro_set_audio_sample", _api.set_audio_sample);
    ok &= sym(_api.handle, "retro_set_audio_sample_batch", _api.set_audio_sample_batch);
    ok &= sym(_api.handle, "retro_set_input_poll", _api.set_input_poll);
    ok &= sym(_api.handle, "retro_set_input_state", _api.set_input_state);
    ok &= sym(_api.handle, "retro_init", _api.init);
    ok &= sym(_api.handle, "retro_deinit", _api.deinit);
    ok &= sym(_api.handle, "retro_api_version", _api.api_version);
    ok &= sym(_api.handle, "retro_get_system_info", _api.get_system_info);
    ok &= sym(_api.handle, "retro_get_system_av_info", _api.get_system_av_info);
    ok &= sym(_api.handle, "retro_set_controller_port_device", _api.set_controller_port_device);
    ok &= sym(_api.handle, "retro_reset", _api.reset);
    ok &= sym(_api.handle, "retro_run", _api.run);
    ok &= sym(_api.handle, "retro_serialize_size", _api.serialize_size);
    ok &= sym(_api.handle, "retro_serialize", _api.serialize);
    ok &= sym(_api.handle, "retro_unserialize", _api.unserialize);
    ok &= sym(_api.handle, "retro_cheat_reset", _api.cheat_reset);
    ok &= sym(_api.handle, "retro_cheat_set", _api.cheat_set);
    ok &= sym(_api.handle, "retro_load_game", _api.load_game);
    ok &= sym(_api.handle, "retro_unload_game", _api.unload_game);
    ok &= sym(_api.handle, "retro_get_region", _api.get_region);
    ok &= sym(_api.handle, "retro_get_memory_data", _api.get_memory_data);
    ok &= sym(_api.handle, "retro_get_memory_size", _api.get_memory_size);
    if (!ok) {
        if (error) *error = [NSError errorWithDomain:@"MKLibretro" code:2 userInfo:@{
            NSLocalizedDescriptionKey: @"Core is missing required libretro entry points"}];
        return NO;
    }

    NSURL *dir = self.systemDirectoryURL;
    _systemDir = [dir URLByAppendingPathComponent:@"system" isDirectory:YES].path.UTF8String;
    _saveDir = [dir URLByAppendingPathComponent:@"saves" isDirectory:YES].path.UTF8String;

    g_activeSession = self;
    [self applyDefaultCoreOptions];
    _api.set_environment(envTrampoline);
    _api.set_video_refresh(videoTrampoline);
    _api.set_audio_sample(audioSampleTrampoline);
    _api.set_audio_sample_batch(audioBatchTrampoline);
    _api.set_input_poll(inputPollTrampoline);
    _api.set_input_state(inputStateTrampoline);
    _api.init();
    _api.set_controller_port_device(0, RETRO_DEVICE_JOYPAD);
    _api.set_controller_port_device(1, RETRO_DEVICE_JOYPAD);

    retro_system_info info{};
    _api.get_system_info(&info);
    retro_game_info game{};
    game.path = self.gameURL.path.UTF8String;
    if (!info.need_fullpath) {
        _gameData = [NSData dataWithContentsOfURL:self.gameURL];
        game.data = _gameData.bytes;
        game.size = _gameData.length;
    }
    if (_hwRender && _hwCallback.context_reset) {
        [EAGLContext setCurrentContext:_glContext];
        _hwCallback.context_reset();
    }
    if (!_api.load_game(&game)) {
        if (error) *error = [NSError errorWithDomain:@"MKLibretro" code:3 userInfo:@{
            NSLocalizedDescriptionKey: NSLocalizedString(@"retro.loadFailed", nil)}];
        _api.deinit();
        g_activeSession = nil;
        return NO;
    }
    retro_system_av_info av{};
    _api.get_system_av_info(&av);
    if (av.timing.fps > 0) _framesPerSecond = av.timing.fps;
    if (av.timing.sample_rate > 0) _sampleRate = av.timing.sample_rate;
    if (av.geometry.aspect_ratio > 0) _aspectRatio = av.geometry.aspect_ratio;
    _frameSize = CGSizeMake(av.geometry.base_width, av.geometry.base_height);
    [self restoreSaveRAM];

    _stop = false;
    _running = YES;
    MKLibretroSession *session = self;
    _thread = std::thread([session] {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
        auto next = std::chrono::steady_clock::now();
        int saveCounter = 0;
        while (!session->_stop.load()) {
            if (session->_paused.load()) {
                std::this_thread::sleep_for(std::chrono::milliseconds(30));
                next = std::chrono::steady_clock::now();
                continue;
            }
            if (session->_netSocket >= 0) {
                // Lockstep: exchange the local player's joypad mask +
                // both analog sticks (12 bytes, network order: BE u32
                // mask, then 4 BE int16 axes) and advance one frame
                // per exchange, after the handshake in
                // netplayHandshake:. Analog must be exchanged too:
                // returning the local stick for Player 1 on both sides
                // desyncs N64/PS1 immediately. The socket has a
                // receive timeout, so a vanished peer is reported via
                // onError instead of freezing the game forever.
                NSInteger localPlayer = session->_netplayHost ? 0 : 1;
                uint8_t out[12], in[12];
                uint32_t local = htonl(session->_buttons[localPlayer].load());
                memcpy(out, &local, 4);
                for (int i = 0; i < 4; i++) {
                    uint16_t v = htons((uint16_t)session->_analog[localPlayer][i].load());
                    memcpy(out + 4 + i * 2, &v, 2);
                }
                ssize_t sent = 0;
                while (sent < 12) {
                    ssize_t n = send(session->_netSocket, out + sent,
                                     12 - (size_t)sent, 0);
                    if (n <= 0) break;
                    sent += n;
                }
                ssize_t got = sent == 12
                    ? recv(session->_netSocket, in, 12, MSG_WAITALL) : -1;
                if (got != 12) {
                    close(session->_netSocket);
                    session->_netSocket = -1;
                    session->_remoteButtons = 0;
                    for (int i = 0; i < 4; i++) session->_remoteAnalog[i] = 0;
                    if (session.onError)
                        session.onError(NSLocalizedString(
                            @"retro.netplayPeerLost", nil));
                } else {
                    uint32_t remote;
                    memcpy(&remote, in, 4);
                    session->_remoteButtons = ntohl(remote);
                    for (int i = 0; i < 4; i++) {
                        uint16_t v;
                        memcpy(&v, in + 4 + i * 2, 2);
                        session->_remoteAnalog[i] = (int16_t)ntohs(v);
                    }
                }
            }
            if (session->_glContext)
                [EAGLContext setCurrentContext:session->_glContext];
            [session->_coreLock lock];
            session->_api.run();
            [session->_coreLock unlock];
            if (session->_rewindEnabled && session->_netSocket < 0 &&
                ++session->_rewindCounter >= 60) {
                session->_rewindCounter = 0;
                [session->_coreLock lock];
                size_t sz = session->_api.serialize_size();
                if (sz && sz <= 64 * 1024 * 1024) {
                    NSMutableData *snap = [NSMutableData dataWithLength:sz];
                    if (session->_api.serialize(snap.mutableBytes, sz)) {
                        [session->_rewindBuffer addObject:snap];
                        NSUInteger total = 0;
                        for (NSData *d in session->_rewindBuffer) total += d.length;
                        while (total > 256 * 1024 * 1024 &&
                               session->_rewindBuffer.count > 1) {
                            total -= session->_rewindBuffer.firstObject.length;
                            [session->_rewindBuffer removeObjectAtIndex:0];
                        }
                    }
                }
                [session->_coreLock unlock];
            }
            if (++saveCounter >= 600) { // persist save RAM every ~10 s
                saveCounter = 0;
                [session persistSaveRAM];
            }
            double fps = session->_framesPerSecond * session->_speed.load();
            if (fps <= 0) fps = 60;
            next += std::chrono::duration_cast<std::chrono::steady_clock::duration>(
                std::chrono::duration<double>(1.0 / fps));
            auto now = std::chrono::steady_clock::now();
            if (next > now) std::this_thread::sleep_until(next);
            else if (now - next > std::chrono::milliseconds(250)) next = now;
        }
    });
    return YES;
}

- (void)stop {
    [self clearAllInput];
    _remoteButtons = 0;
    if (_netSocket >= 0) { shutdown(_netSocket, SHUT_RDWR); close(_netSocket); _netSocket = -1; }
    if (!_running) return;
    _stop = true;
    if (_thread.joinable()) _thread.join();
    [self persistSaveRAM];
    [_coreLock lock];
    _api.unload_game();
    _api.deinit();
    [_coreLock unlock];
    if (g_activeSession == self) g_activeSession = nil;
    _running = NO;
}

- (BOOL)paused { return _paused.load(); }
- (void)setPaused:(BOOL)paused { _paused = paused; }
- (double)speedMultiplier { return _speed.load(); }
- (void)setSpeedMultiplier:(double)speed { _speed = MAX(0.25, MIN(5.0, speed)); }

- (NSInteger)localPlayerIndex {
    return _netSocket >= 0 && !_netplayHost ? 1 : 0;
}
- (void)setButton:(MKRetroButton)button pressed:(BOOL)pressed {
    // Local sources drive the local player: player 0 offline/host,
    // player 1 as netplay joiner (whose packet is sent from slot 1).
    [self setButton:button pressed:pressed player:self.localPlayerIndex];
}
- (void)setButton:(MKRetroButton)button pressed:(BOOL)pressed
           player:(NSInteger)player {
    if (player < 0 || player > 1 || (NSInteger)button < 0 || button > 15)
        return;
    uint32_t mask = 1u << (unsigned)button;
    if (pressed) _buttons[player] |= mask; else _buttons[player] &= ~mask;
}
- (void)setAnalogX:(float)x y:(float)y rightStick:(BOOL)right {
    [self setAnalogX:x y:y rightStick:right player:self.localPlayerIndex];
}
- (void)setAnalogX:(float)x y:(float)y rightStick:(BOOL)right
            player:(NSInteger)player {
    if (player < 0 || player > 1) return;
    int base = right ? 2 : 0;
    _analog[player][base] = (int16_t)(MAX(-1.0f, MIN(1.0f, x)) * 32767);
    _analog[player][base + 1] = (int16_t)(MAX(-1.0f, MIN(1.0f, y)) * 32767);
}
- (void)clearInputForPlayer:(NSInteger)player {
    if (player < 0 || player > 1) return;
    _buttons[player] = 0;
    for (int i = 0; i < 4; i++) _analog[player][i] = 0;
}
- (void)clearAllInput {
    [self clearInputForPlayer:0];
    [self clearInputForPlayer:1];
    _pointer[0] = 0; _pointer[1] = 0; _pointerPressed = false;
}

- (void)setPointerX:(float)x y:(float)y pressed:(BOOL)pressed {
    _pointer[0] = (int16_t)(MAX(-1.0f, MIN(1.0f, x)) * 32767);
    _pointer[1] = (int16_t)(MAX(-1.0f, MIN(1.0f, y)) * 32767);
    _pointerPressed = pressed;
}
- (void)persistSaveRAM {
    if (!_api.get_memory_data) return;
    [_coreLock lock];
    void *data = _api.get_memory_data(RETRO_MEMORY_SAVE_RAM);
    size_t size = _api.get_memory_size(RETRO_MEMORY_SAVE_RAM);
    NSData *copy = (data && size) ? [NSData dataWithBytes:data length:size] : nil;
    [_coreLock unlock];
    if (copy) [copy writeToURL:self.saveRAMURL atomically:YES];
}
- (void)restoreSaveRAM {
    NSData *saved = [NSData dataWithContentsOfURL:self.saveRAMURL];
    if (!saved.length) return;
    void *data = _api.get_memory_data(RETRO_MEMORY_SAVE_RAM);
    size_t size = _api.get_memory_size(RETRO_MEMORY_SAVE_RAM);
    if (data && size) memcpy(data, saved.bytes, MIN(size, saved.length));
}

- (BOOL)saveStateToSlot:(NSInteger)slot error:(NSError **)error {
    [_coreLock lock];
    size_t size = _api.serialize_size();
    NSMutableData *data = [NSMutableData dataWithLength:size];
    BOOL ok = size && _api.serialize(data.mutableBytes, size);
    [_coreLock unlock];
    if (!ok) {
        if (error) *error = [NSError errorWithDomain:@"MKLibretro" code:4 userInfo:@{
            NSLocalizedDescriptionKey: NSLocalizedString(@"retro.stateFailed", nil)}];
        return NO;
    }
    return [data writeToURL:[self stateURLForSlot:slot] options:NSDataWritingAtomic error:error];
}
- (BOOL)loadStateFromSlot:(NSInteger)slot error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfURL:[self stateURLForSlot:slot]];
    if (!data.length) {
        if (error) *error = [NSError errorWithDomain:@"MKLibretro" code:5 userInfo:@{
            NSLocalizedDescriptionKey: NSLocalizedString(@"retro.stateMissing", nil)}];
        return NO;
    }
    [_coreLock lock];
    BOOL ok = _api.unserialize(data.bytes, data.length);
    [_coreLock unlock];
    if (!ok && error) *error = [NSError errorWithDomain:@"MKLibretro" code:6 userInfo:@{
        NSLocalizedDescriptionKey: NSLocalizedString(@"retro.stateFailed", nil)}];
    return ok;
}
- (BOOL)stateExistsForSlot:(NSInteger)slot {
    return [NSFileManager.defaultManager fileExistsAtPath:[self stateURLForSlot:slot].path];
}
- (void)applyCheatCode:(NSString *)code enabled:(BOOL)enabled index:(NSUInteger)index {
    [_coreLock lock];
    _api.cheat_set((unsigned)index, enabled, code.UTF8String);
    [_coreLock unlock];
}
- (void)resetGame {
    [_coreLock lock];
    _api.reset();
    [_coreLock unlock];
}

#pragma mark - Core callbacks

- (BOOL)environment:(unsigned)cmd data:(void *)data {
    switch (cmd) {
        case RETRO_ENVIRONMENT_GET_CAN_DUPE:
            *(bool *)data = true; return YES;
        case RETRO_ENVIRONMENT_GET_SYSTEM_DIRECTORY:
        case RETRO_ENVIRONMENT_GET_CORE_ASSETS_DIRECTORY:
            *(const char **)data = _systemDir.c_str(); return YES;
        case RETRO_ENVIRONMENT_GET_SAVE_DIRECTORY:
            *(const char **)data = _saveDir.c_str(); return YES;
        case RETRO_ENVIRONMENT_GET_LIBRETRO_PATH:
            *(const char **)data = _corePath.c_str(); return YES;
        case RETRO_ENVIRONMENT_SET_PIXEL_FORMAT:
            _pixelFormat = *(int *)data; return YES;
        case RETRO_ENVIRONMENT_GET_VARIABLE: {
            auto *var = (retro_variable *)data;
            NSString *value = _options[[NSString stringWithUTF8String:var->key ?: ""]];
            var->value = value ? value.UTF8String : nullptr;
            return value != nil;
        }
        case RETRO_ENVIRONMENT_GET_VARIABLE_UPDATE:
            *(bool *)data = false; return YES;
        case RETRO_ENVIRONMENT_GET_LOG_INTERFACE:
            ((retro_log_callback *)data)->log = logTrampoline; return YES;
        case RETRO_ENVIRONMENT_GET_LANGUAGE:
            *(unsigned *)data = 0; return YES; // English; cores localize via options
        case RETRO_ENVIRONMENT_GET_JIT_CAPABLE:
            *(bool *)data = false; return YES; // never: App Store build has no JIT
        case RETRO_ENVIRONMENT_GET_TARGET_SAMPLE_RATE:
            *(unsigned *)data = 48000; return YES;
        case RETRO_ENVIRONMENT_SET_GEOMETRY: {
            auto *geo = (retro_game_geometry *)data;
            if (geo->aspect_ratio > 0) _aspectRatio = geo->aspect_ratio;
            _frameSize = CGSizeMake(geo->base_width, geo->base_height);
            return YES;
        }
        case RETRO_ENVIRONMENT_SET_SYSTEM_AV_INFO: {
            auto *av = (retro_system_av_info *)data;
            if (av->timing.fps > 0) _framesPerSecond = av->timing.fps;
            if (av->timing.sample_rate > 0) _sampleRate = av->timing.sample_rate;
            if (av->geometry.aspect_ratio > 0) _aspectRatio = av->geometry.aspect_ratio;
            return YES;
        }
        case RETRO_ENVIRONMENT_SET_HW_RENDER: {
            auto *cb = (retro_hw_render_callback *)data;
            if (cb->context_type != RETRO_HW_CONTEXT_OPENGLES2 &&
                cb->context_type != RETRO_HW_CONTEXT_OPENGLES3 &&
                cb->context_type != RETRO_HW_CONTEXT_OPENGLES_VERSION)
                return NO; // Vulkan/desktop GL cores are refused honestly
            _hwCallback = *cb;
            _hwRender = YES;
            if (!_glContext) {
                _glContext = [[EAGLContext alloc]
                    initWithAPI:kEAGLRenderingAPIOpenGLES3];
                if (!_glContext) return NO;
            }
            [EAGLContext setCurrentContext:_glContext];
            _hwBottomLeftOrigin = cb->bottom_left_origin;
            cb->get_current_framebuffer = []() -> uintptr_t {
                return [g_activeSession currentFramebuffer];
            };
            cb->get_proc_address = [](const char *sym) -> void * {
                return dlsym(RTLD_DEFAULT, sym);
            };
            return YES;
        }
        case RETRO_ENVIRONMENT_GET_PREFERRED_HW_RENDER:
            *(unsigned *)data = RETRO_HW_CONTEXT_OPENGLES3;
            return YES;
        case RETRO_ENVIRONMENT_SET_DISK_CONTROL_INTERFACE:
            _diskControl = *(retro_disk_control_callback *)data;
            _hasDiskControl = YES;
            return YES;
        case RETRO_ENVIRONMENT_SET_DISK_CONTROL_EXT_INTERFACE: {
            auto *ext = (retro_disk_control_ext_callback *)data;
            _diskControl.set_eject_state = ext->set_eject_state;
            _diskControl.get_eject_state = ext->get_eject_state;
            _diskControl.get_image_index = ext->get_image_index;
            _diskControl.set_image_index = ext->set_image_index;
            _diskControl.get_num_images = ext->get_num_images;
            _diskControl.replace_image_index = ext->replace_image_index;
            _diskControl.add_image_index = ext->add_image_index;
            _hasDiskControl = YES;
            return YES;
        }
        case RETRO_ENVIRONMENT_GET_DISK_CONTROL_INTERFACE_VERSION:
            *(unsigned *)data = 1;
            return YES;
        case RETRO_ENVIRONMENT_GET_INPUT_BITMASKS:
            return YES;
        case RETRO_ENVIRONMENT_GET_CORE_OPTIONS_VERSION:
            // We accept SET_CORE_OPTIONS_V2 definitions (below) and
            // answer GET_VARIABLE from our defaults table; cores that
            // ask (ARMSX2) then register categorised options instead
            // of the legacy flat list.
            *(unsigned *)data = 2;
            return YES;
        case RETRO_ENVIRONMENT_SET_CORE_OPTIONS:
        case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_INTL:
        case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2:
        case RETRO_ENVIRONMENT_SET_CORE_OPTIONS_V2_INTL:
        case RETRO_ENVIRONMENT_SET_VARIABLES:
        case RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS:
        case RETRO_ENVIRONMENT_SET_CONTROLLER_INFO:
        case RETRO_ENVIRONMENT_SET_SUBSYSTEM_INFO:
        case RETRO_ENVIRONMENT_SET_MESSAGE:
        case RETRO_ENVIRONMENT_SET_MESSAGE_EXT:
            return YES; // accepted; options come from our defaults table
        case RETRO_ENVIRONMENT_GET_FASTFORWARDING:
            *(bool *)data = _speed.load() > 1.0;
            return YES;
        default:
            return NO; // unsupported environment commands are refused, not faked
    }
}

- (void)videoRefresh:(const void *)data width:(unsigned)w height:(unsigned)h pitch:(size_t)pitch {
    if (!w || !h || !self.onFrame) return;
    if (data == (const void *)(intptr_t)-1) {
        // Hardware-rendered frame in our FBO: read back as BGRA.
        [self ensureGLFramebufferWidth:w height:h];
        NSMutableData *bgra = [NSMutableData dataWithLength:(NSUInteger)w * h * 4];
        glBindFramebuffer(GL_FRAMEBUFFER, _glFramebuffer);
        glReadPixels(0, 0, (GLsizei)w, (GLsizei)h, GL_RGBA, GL_UNSIGNED_BYTE,
                     bgra.mutableBytes);
        {   // RGBA -> BGRA channel swap for the Metal presenter
            uint8_t *px = (uint8_t *)bgra.mutableBytes;
            for (NSUInteger i = 0; i < (NSUInteger)w * h; i++) {
                uint8_t tmp = px[i*4]; px[i*4] = px[i*4+2]; px[i*4+2] = tmp;
            }
        }
        if (_hwBottomLeftOrigin) {
            NSMutableData *flipped = [NSMutableData dataWithLength:bgra.length];
            const uint8_t *src = (const uint8_t *)bgra.bytes;
            uint8_t *dst = (uint8_t *)flipped.mutableBytes;
            for (unsigned y = 0; y < h; y++)
                memcpy(dst + (NSUInteger)y * w * 4,
                       src + (NSUInteger)(h - 1 - y) * w * 4, w * 4);
            bgra = flipped;
        }
        self.onFrame(bgra, w, h);
        return;
    }
    if (!data) return; // duped frame
    NSMutableData *bgra = [NSMutableData dataWithLength:(NSUInteger)w * h * 4];
    uint8_t *dst = (uint8_t *)bgra.mutableBytes;
    const uint8_t *src = (const uint8_t *)data;
    for (unsigned y = 0; y < h; y++) {
        const uint8_t *row = src + y * pitch;
        uint8_t *out = dst + (NSUInteger)y * w * 4;
        if (_pixelFormat == RETRO_PIXEL_FORMAT_XRGB8888) {
            for (unsigned x = 0; x < w; x++) {
                out[x*4+0] = row[x*4+0]; out[x*4+1] = row[x*4+1];
                out[x*4+2] = row[x*4+2]; out[x*4+3] = 255;
            }
        } else if (_pixelFormat == RETRO_PIXEL_FORMAT_RGB565) {
            for (unsigned x = 0; x < w; x++) {
                uint16_t p = ((const uint16_t *)row)[x];
                out[x*4+0] = (uint8_t)((p & 0x1F) << 3);
                out[x*4+1] = (uint8_t)(((p >> 5) & 0x3F) << 2);
                out[x*4+2] = (uint8_t)(((p >> 11) & 0x1F) << 3);
                out[x*4+3] = 255;
            }
        } else { // 0RGB1555
            for (unsigned x = 0; x < w; x++) {
                uint16_t p = ((const uint16_t *)row)[x];
                out[x*4+0] = (uint8_t)((p & 0x1F) << 3);
                out[x*4+1] = (uint8_t)(((p >> 5) & 0x1F) << 3);
                out[x*4+2] = (uint8_t)(((p >> 10) & 0x1F) << 3);
                out[x*4+3] = 255;
            }
        }
    }
    self.onFrame(bgra, w, h);
}

- (void)audioBatch:(const int16_t *)data frames:(size_t)frames {
    if (!data || !frames || !self.onAudio) return;
    self.onAudio([NSData dataWithBytes:data length:frames * 4], frames);
}

- (int16_t)inputStatePort:(unsigned)port device:(unsigned)device index:(unsigned)index id:(unsigned)id {
    if (port > 1) return 0;
    BOOL netplay = _netSocket >= 0;
    BOOL isLocalPort = !netplay || (NSInteger)port == self.localPlayerIndex;
    if (device == RETRO_DEVICE_JOYPAD) {
        uint32_t mask = isLocalPort ? _buttons[port].load()
                                    : _remoteButtons.load();
        if (id == 256) return (int16_t)mask; // RETRO_DEVICE_ID_JOYPAD_MASK
        if (id > 15) return 0;
        return (mask >> id) & 1;
    }
    if (device == RETRO_DEVICE_ANALOG && index < 2 && id < 2) {
        return isLocalPort ? _analog[port][index * 2 + id].load()
                           : _remoteAnalog[index * 2 + id].load();
    }
    if (port != 0) return 0;
    if (device == RETRO_DEVICE_POINTER) {
        if (id == 0) return _pointer[0].load();
        if (id == 1) return _pointer[1].load();
        if (id == 2) return _pointerPressed.load() ? 1 : 0;
    }
    return 0;
}


- (BOOL)netplayActive { return _netSocket >= 0; }

+ (BOOL)netplaySupportedForSystemIdentifier:(NSString *)identifier {
    // Real Player-2 port + interpreter core that can plausibly stay
    // deterministic under input-only sync. Everything else is refused
    // rather than offered as a control that does nothing or desyncs:
    // GB/GBC/GBA (link cable is not a controller port; mGBA libretro
    // exposes no link), DS/PSP (single player; native online instead),
    // GC/Wii (Dolphin dual-core + Wiimote IR, JIT-less speed), PS2
    // (DEV9, multi-threaded), Wii U/3DS (direct cores, own online).
    static NSSet<NSString *> *supported;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        supported = [NSSet setWithArray:@[@"nes", @"snes", @"n64", @"psx"]];
    });
    return [supported containsObject:identifier ?: @""];
}

static NSError *MKNetplayError(NSInteger code, NSString *key) {
    return [NSError errorWithDomain:@"MKLibretro" code:code userInfo:@{
        NSLocalizedDescriptionKey: NSLocalizedString(key, nil)}];
}

static void MKSetNetplayTimeouts(int fd, int seconds) {
    timeval tv{seconds, 0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    int noDelay = 1;
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &noDelay, sizeof(noDelay));
}

static BOOL MKSendAll(int fd, const void *buf, size_t len) {
    const uint8_t *p = (const uint8_t *)buf;
    while (len) {
        ssize_t n = send(fd, p, len, 0);
        if (n <= 0) return NO;
        p += n; len -= (size_t)n;
    }
    return YES;
}

/// FNV-1a over the file size plus head/middle/tail samples. Enough to
/// catch "different game / different dump" without hashing a whole
/// disc image before connecting; it is an identity check between two
/// cooperating peers, not a security mechanism.
static uint64_t MKGameIdentityHash(NSURL *url, uint64_t *outSize) {
    uint64_t hash = 1469598103934665603ull;
    auto mix = [&hash](const uint8_t *p, size_t n) {
        for (size_t i = 0; i < n; i++) { hash ^= p[i]; hash *= 1099511628211ull; }
    };
    NSNumber *sizeNum = nil;
    [url getResourceValue:&sizeNum forKey:NSURLFileSizeKey error:nil];
    uint64_t size = sizeNum.unsignedLongLongValue;
    if (outSize) *outSize = size;
    mix((const uint8_t *)&size, sizeof(size));
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingFromURL:url error:nil];
    if (!fh) return hash;
    const uint64_t sample = 256 * 1024;
    uint64_t offsets[3] = {0, size > sample ? (size - sample) / 2 : 0,
                           size > sample ? size - sample : 0};
    for (int i = 0; i < 3; i++) {
        @try {
            [fh seekToFileOffset:offsets[i]];
            NSData *data = [fh readDataOfLength:(NSUInteger)MIN(sample, size)];
            mix((const uint8_t *)data.bytes, data.length);
        } @catch (NSException *) { break; }
    }
    [fh closeFile];
    return hash;
}

- (BOOL)netplayHandshake:(NSError **)error {
    // Fixed 40-byte hello: magic, protocol version, role, game size,
    // game identity hash, system identifier. Both sides send first,
    // then read, so neither blocks the other.
    struct __attribute__((packed)) Hello {
        char magic[8]; uint32_t version; uint32_t role;
        uint64_t gameSize; uint64_t gameHash; char system[8];
    } mine{}, theirs{};
    memcpy(mine.magic, "MIKANNP1", 8);
    mine.version = htonl(1);
    mine.role = htonl(_netplayHost ? 1 : 2);
    uint64_t size = 0;
    uint64_t hash = MKGameIdentityHash(self.gameURL, &size);
    mine.gameSize = ((uint64_t)htonl((uint32_t)(size >> 32)) << 32) |
                    htonl((uint32_t)size);
    mine.gameHash = ((uint64_t)htonl((uint32_t)(hash >> 32)) << 32) |
                    htonl((uint32_t)hash);
    const char *sys = self.system.identifier.UTF8String ?: "";
    memcpy(mine.system, sys, MIN(strlen(sys), sizeof(mine.system)));
    if (!MKSendAll(_netSocket, &mine, sizeof(mine)) ||
        recv(_netSocket, &theirs, sizeof(theirs), MSG_WAITALL) !=
            (ssize_t)sizeof(theirs)) {
        if (error) *error = MKNetplayError(14, @"retro.netplayFailed");
        return NO;
    }
    BOOL ok = memcmp(theirs.magic, "MIKANNP1", 8) == 0 &&
              ntohl(theirs.version) == 1 &&
              ntohl(theirs.role) == (_netplayHost ? 2u : 1u) &&
              theirs.gameSize == mine.gameSize &&
              theirs.gameHash == mine.gameHash &&
              memcmp(theirs.system, mine.system, sizeof(mine.system)) == 0;
    if (!ok && error) *error = MKNetplayError(15, @"retro.netplayMismatch");
    return ok;
}

- (void)cancelNetplay {
    _netplayCancelled = true;
    int listener = _netListener.exchange(-1);
    if (listener >= 0) { shutdown(listener, SHUT_RDWR); close(listener); }
    if (_netSocket >= 0) { shutdown(_netSocket, SHUT_RDWR); close(_netSocket); _netSocket = -1; }
}

- (BOOL)hostNetplayOnPort:(uint16_t)port error:(NSError **)error {
    if (![MKLibretroSession netplaySupportedForSystemIdentifier:
            self.system.identifier]) {
        if (error) *error = MKNetplayError(16, @"retro.netplayUnsupported");
        return NO;
    }
    _netplayCancelled = false;
    int listener = socket(AF_INET, SOCK_STREAM, 0);
    int yes = 1;
    setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_addr.s_addr = INADDR_ANY;
    addr.sin_port = htons(port);
    if (listener < 0 || bind(listener, (sockaddr *)&addr, sizeof(addr)) != 0 ||
        listen(listener, 1) != 0) {
        if (error) *error = MKNetplayError(10, @"retro.netplayFailed");
        if (listener >= 0) close(listener);
        return NO;
    }
    _netListener = listener;
    // Wait up to 60 s for the joiner, in slices so Cancel works.
    int accepted = -1;
    for (int waited = 0; waited < 600 && !_netplayCancelled.load(); waited++) {
        fd_set rfds; FD_ZERO(&rfds); FD_SET(listener, &rfds);
        timeval tv{0, 100000};
        int ready = select(listener + 1, &rfds, nullptr, nullptr, &tv);
        if (ready > 0) { accepted = accept(listener, nullptr, nullptr); break; }
        if (ready < 0 && errno != EINTR) break;
    }
    // cancelNetplay may already have closed the listener; only close
    // it here if we still own it (avoid closing a reused fd).
    if (_netListener.exchange(-1) == listener) close(listener);
    if (accepted < 0) {
        if (error) *error = MKNetplayError(11, _netplayCancelled.load()
            ? @"retro.netplayCancelled" : @"retro.netplayTimeout");
        return NO;
    }
    _netSocket = accepted;
    _netplayHost = YES;
    MKSetNetplayTimeouts(_netSocket, 10);
    if (![self netplayHandshake:error]) {
        close(_netSocket); _netSocket = -1;
        return NO;
    }
    MKSetNetplayTimeouts(_netSocket, 5);
    return YES;
}

- (BOOL)joinNetplayAtHost:(NSString *)host port:(uint16_t)port error:(NSError **)error {
    if (![MKLibretroSession netplaySupportedForSystemIdentifier:
            self.system.identifier]) {
        if (error) *error = MKNetplayError(16, @"retro.netplayUnsupported");
        return NO;
    }
    NSString *trimmed = [host stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!trimmed.length) {
        if (error) *error = MKNetplayError(17, @"retro.netplayAddress");
        return NO;
    }
    _netplayCancelled = false;
    addrinfo hints{};
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    addrinfo *result = nullptr;
    NSString *portString = [NSString stringWithFormat:@"%u", port];
    if (getaddrinfo(trimmed.UTF8String, portString.UTF8String,
                    &hints, &result) != 0) {
        if (error) *error = MKNetplayError(12, @"retro.netplayFailed");
        return NO;
    }
    BOOL connected = NO;
    for (addrinfo *ai = result; ai && !connected && !_netplayCancelled.load();
         ai = ai->ai_next) {
        int fd = socket(ai->ai_family, ai->ai_socktype, ai->ai_protocol);
        if (fd < 0) continue;
        int flags = fcntl(fd, F_GETFL, 0);
        fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        int rc = connect(fd, ai->ai_addr, ai->ai_addrlen);
        if (rc != 0 && errno == EINPROGRESS) {
            fd_set wfds; FD_ZERO(&wfds); FD_SET(fd, &wfds);
            timeval tv{10, 0};
            rc = select(fd + 1, nullptr, &wfds, nullptr, &tv) > 0 ? 0 : -1;
            if (rc == 0) {
                int soError = 0; socklen_t len = sizeof(soError);
                getsockopt(fd, SOL_SOCKET, SO_ERROR, &soError, &len);
                if (soError) rc = -1;
            }
        }
        fcntl(fd, F_SETFL, flags);
        if (rc == 0 && !_netplayCancelled.load()) {
            _netSocket = fd; connected = YES;
        }
        else close(fd);
    }
    freeaddrinfo(result);
    if (!connected) {
        _netSocket = -1;
        if (error) *error = MKNetplayError(13, _netplayCancelled.load()
            ? @"retro.netplayCancelled" : @"retro.netplayTimeout");
        return NO;
    }
    _netplayHost = NO;
    MKSetNetplayTimeouts(_netSocket, 10);
    if (![self netplayHandshake:error]) {
        close(_netSocket); _netSocket = -1;
        return NO;
    }
    MKSetNetplayTimeouts(_netSocket, 5);
    return YES;
}


#pragma mark - HW render, disks, rewind, options

- (uintptr_t)currentFramebuffer {
    unsigned w = (unsigned)MAX(320, (int)_frameSize.width);
    unsigned h = (unsigned)MAX(240, (int)_frameSize.height);
    [self ensureGLFramebufferWidth:w height:h];
    return (uintptr_t)_glFramebuffer;
}
- (void)ensureGLFramebufferWidth:(unsigned)w height:(unsigned)h {
    if (_glFramebuffer && _glWidth >= w && _glHeight >= h) return;
    if (!_glContext) return;
    [EAGLContext setCurrentContext:_glContext];
    if (!_glFramebuffer) glGenFramebuffers(1, &_glFramebuffer);
    if (!_glColorTexture) glGenTextures(1, &_glColorTexture);
    if (!_glDepthRenderbuffer) glGenRenderbuffers(1, &_glDepthRenderbuffer);
    _glWidth = MAX(w, _glWidth);
    _glHeight = MAX(h, _glHeight);
    glBindTexture(GL_TEXTURE_2D, _glColorTexture);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, (GLsizei)_glWidth, (GLsizei)_glHeight,
                 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
    glBindRenderbuffer(GL_RENDERBUFFER, _glDepthRenderbuffer);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH24_STENCIL8,
                          (GLsizei)_glWidth, (GLsizei)_glHeight);
    glBindFramebuffer(GL_FRAMEBUFFER, _glFramebuffer);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                           GL_TEXTURE_2D, _glColorTexture, 0);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_STENCIL_ATTACHMENT,
                              GL_RENDERBUFFER, _glDepthRenderbuffer);
}

- (NSUInteger)discCount {
    if (!_hasDiskControl || !_diskControl.get_num_images) return 0;
    [_coreLock lock];
    unsigned n = _diskControl.get_num_images();
    [_coreLock unlock];
    return n;
}
- (NSUInteger)currentDisc {
    if (!_hasDiskControl || !_diskControl.get_image_index) return 0;
    [_coreLock lock];
    unsigned i = _diskControl.get_image_index();
    [_coreLock unlock];
    return i;
}
- (BOOL)swapToDisc:(NSUInteger)index {
    if (!_hasDiskControl) return NO;
    [_coreLock lock];
    BOOL ok = _diskControl.set_eject_state(true) &&
              _diskControl.set_image_index((unsigned)index) &&
              _diskControl.set_eject_state(false);
    [_coreLock unlock];
    return ok;
}

- (BOOL)rewindEnabled { return _rewindEnabled; }
- (void)setRewindEnabled:(BOOL)enabled {
    _rewindEnabled = enabled;
    if (!enabled) [_rewindBuffer removeAllObjects];
}
- (BOOL)rewindStep {
    if (_rewindBuffer.count < 2) return NO;
    [_rewindBuffer removeLastObject];
    NSData *snap = _rewindBuffer.lastObject;
    [_coreLock lock];
    BOOL ok = _api.unserialize(snap.bytes, snap.length);
    [_coreLock unlock];
    return ok;
}

- (void)setCoreOption:(NSString *)value forKey:(NSString *)key {
    _options[key] = value;
}
- (void)applyDefaultCoreOptions {
    // Interpreter-only, max-performance defaults per system. Keys are
    // the cores' published option names; unknown keys are ignored by
    // cores, and GET_VARIABLE only answers for keys set here.
    NSDictionary<NSString *, NSDictionary *> *defaults = @{
        @"n64": @{@"mupen64plus-cpucore": @"cached_interpreter",
                  @"mupen64plus-rdp-plugin": @"gliden64",
                  @"mupen64plus-rsp-plugin": @"hle",
                  @"mupen64plus-43screensize": @"640x480"},
        @"psx": @{@"swanstation_CPU_ExecutionMode": @"CachedInterpreter",
                  @"swanstation_CPU_FastmemMode": @"Disabled",
                  @"swanstation_GPU_Renderer": @"Software",
                  @"swanstation_GPU_ResolutionScale": @"1"},
        // PPSSPP libretro values are "JIT" / "IR JIT" / "Interpreter";
        // Mikan is interpreter-only, so never select a JIT-named core.
        @"psp": @{@"ppsspp_cpu_core": @"Interpreter",
                  @"ppsspp_backend": @"opengl",
                  @"ppsspp_internal_resolution": @"960x544"},
        // parallel-gx1 option values: cpu_core "5" = CachedInterpreter
        // (the only core in the Mikan build; JitArm64 is patched out),
        // renderer "Hardware" = GLES via the host HW-render FBO.
        @"gc": @{@"dolphin_cpu_core": @"5",
                 @"dolphin_renderer": @"Hardware",
                 @"dolphin_dsp_jit": @"disabled",
                 @"dolphin_dsp_hle": @"enabled"},
        @"wii": @{@"dolphin_cpu_core": @"5",
                  @"dolphin_renderer": @"Hardware",
                  @"dolphin_dsp_jit": @"disabled",
                  @"dolphin_dsp_hle": @"enabled"},
        // ARMSX2 libretro core options (pcsx2-libretro/Main.cpp at the
        // pinned commit). There is no CPU-core option: interpreter-only
        // is a build-time property (recompilers excluded, see
        // docs/PS2.md), never a runtime toggle. Software GS at native
        // resolution is the only renderer this host can present today
        // (the core's Vulkan/GL paths need a shared HW context; the
        // iOS build has neither). VU1 thread off: MTVU assumes the VU1
        // recompiler. Cheats on so .pnach files in cheats/ load.
        @"ps2": @{@"armsx2_renderer": @"Software",
                  @"armsx2_upscale": @"1x",
                  @"armsx2_fast_boot": @"enabled",
                  @"armsx2_cheats": @"enabled",
                  @"armsx2_vu1_thread": @"off",
                  @"armsx2_ee_cycle_rate": @"100%"},
        @"nds": @{@"melonds_jit_enable": @"disabled",
                  @"melonds_opengl_renderer": @"disabled"},
    };
    NSDictionary *table = defaults[self.system.identifier];
    for (NSString *key in table)
        if (!_options[key]) _options[key] = table[key];
    [self applyOnlineCoreOptions];
}

/// User-configured custom-server options (Settings > By System >
/// <system> > Online). Keys in NSUserDefaults must stay in sync with
/// MKSettingsViewController. Only options the pinned cores actually
/// expose are set; see docs/ONLINE.md for the per-system evidence.
/// Nothing here bundles a server, firmware, keys, or accounts: these
/// are addresses the user chose, passed to the core at load time.
/// Real-server connections are unverified on device.
- (void)applyOnlineCoreOptions {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *system = self.system.identifier;
    if ([system isEqualToString:@"nds"]) {
        // melonDS DS (JesseTG/melonds-ds): melonds_network_mode
        // (indirect = libslirp, compiled in by default; direct/pcap
        // is not offered, iOS apps cannot capture raw frames) and
        // melonds_firmware_wfc_dns, whose parser accepts any IPv4
        // address, not only the listed presets. "default" in our
        // defaults means: leave the firmware DNS alone, so the core
        // option is not set at all.
        NSString *mode = [defaults stringForKey:@"MKOnlineNDSMode"];
        _options[@"melonds_network_mode"] =
            [mode isEqualToString:@"disabled"] ? @"disabled" : @"indirect";
        NSString *dns = [defaults stringForKey:@"MKOnlineNDSDNS"];
        if (!dns.length) dns = @"178.62.43.212"; // Kaeru WFC, the core default
        if (![dns isEqualToString:@"default"])
            _options[@"melonds_firmware_wfc_dns"] = dns;
    } else if ([system isEqualToString:@"psp"]) {
        // PPSSPP libretro network options. WLAN defaults off in the
        // core ("Beta, may break games"), so it stays off until the
        // user turns it on. The adhoc server option's parser copies
        // any string verbatim into sProAdhocServer (only the literal
        // "IP address" switches to per-digit options), so a custom
        // hostname/IP can be passed directly.
        BOOL wlan = [defaults boolForKey:@"MKOnlinePSPWLAN"];
        _options[@"ppsspp_enable_wlan"] = wlan ? @"enabled" : @"disabled";
        NSString *server = [defaults stringForKey:@"MKOnlinePSPServer"];
        _options[@"ppsspp_change_pro_ad_hoc_server_address"] =
            server.length ? server : @"socom.cc"; // core default
        _options[@"ppsspp_enable_builtin_pro_ad_hoc_server"] =
            [defaults boolForKey:@"MKOnlinePSPBuiltinServer"]
                ? @"enabled" : @"disabled";
        _options[@"ppsspp_enable_upnp"] =
            [defaults boolForKey:@"MKOnlinePSPUPnP"] ? @"enabled" : @"disabled";
        _options[@"ppsspp_wlan_channel"] = @"Auto";
        // Stable MAC: unset, the core invents a random MAC every launch
        // (and tries to write it back via SET_VARIABLE, which this host
        // refuses), so adhoc identity would change each session.
        // Generate one locally-administered MAC once and reuse it.
        NSString *mac = [defaults stringForKey:@"MKOnlinePSPMAC"];
        if (mac.length != 12) {
            NSMutableString *generated = [NSMutableString string];
            for (int i = 0; i < 6; i++) {
                uint8_t byte = (uint8_t)arc4random_uniform(256);
                if (i == 0) byte = (byte & 0xFE) | 0x02;
                [generated appendFormat:@"%02x", byte];
            }
            mac = generated;
            [defaults setObject:mac forKey:@"MKOnlinePSPMAC"];
        }
        for (int i = 0; i < 12; i++) {
            NSString *key = [NSString stringWithFormat:
                @"ppsspp_change_mac_address%02d", i + 1];
            _options[key] = [mac substringWithRange:NSMakeRange(i, 1)];
        }
    } else if ([system isEqualToString:@"gc"]) {
        // Dolphin (parallel-gx1): the only network-related libretro
        // option is the GC SP1 device. "12" is EthernetBuiltIn, the
        // slirp-based broadband adapter compiled into the core; its
        // DNS comes from Dolphin.ini [Core] BBA_BUILTIN_DNS (core
        // default 3.18.217.27, Schthack PSO), which Boot.cpp does not
        // override, so writing that one key in the user config the
        // core already reads is the supported user-config path.
        BOOL bba = [defaults boolForKey:@"MKOnlineGCBBA"];
        _options[@"dolphin_gc_sp1"] = bba ? @"12" : @"255";
        if (bba && _saveDir.size()) {
            NSString *dns = [defaults stringForKey:@"MKOnlineGCBBADNS"];
            if (!dns.length) dns = @"3.18.217.27";
            NSString *configDir = [[NSString stringWithUTF8String:_saveDir.c_str()]
                stringByAppendingPathComponent:@"User/Config"];
            [NSFileManager.defaultManager createDirectoryAtPath:configDir
                withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *iniPath = [configDir
                stringByAppendingPathComponent:@"Dolphin.ini"];
            NSString *existing = [NSString stringWithContentsOfFile:iniPath
                encoding:NSUTF8StringEncoding error:nil] ?: @"";
            NSMutableArray<NSString *> *lines = [[existing
                componentsSeparatedByString:@"\n"] mutableCopy];
            NSString *entry = [@"BBA_BUILTIN_DNS = " stringByAppendingString:dns];
            BOOL inCore = NO, replaced = NO;
            NSInteger coreHeader = -1;
            for (NSUInteger i = 0; i < lines.count; i++) {
                NSString *line = [lines[i] stringByTrimmingCharactersInSet:
                    NSCharacterSet.whitespaceCharacterSet];
                if ([line hasPrefix:@"["]) {
                    inCore = [line isEqualToString:@"[Core]"];
                    if (inCore) coreHeader = (NSInteger)i;
                } else if (inCore && [line hasPrefix:@"BBA_BUILTIN_DNS"]) {
                    lines[i] = entry; replaced = YES; break;
                }
            }
            if (!replaced) {
                if (coreHeader >= 0)
                    [lines insertObject:entry atIndex:(NSUInteger)coreHeader + 1];
                else {
                    if (existing.length && ![existing hasSuffix:@"\n"])
                        [lines addObject:@""];
                    [lines addObject:@"[Core]"];
                    [lines addObject:entry];
                }
            }
            [[lines componentsJoinedByString:@"\n"] writeToFile:iniPath
                atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
    }
    // wii: no libretro network/DNS option exists in parallel-gx1 and
    // Wii network settings live in the user-supplied NAND, so there
    // is nothing honest to set here (docs/ONLINE.md). gb/gbc/gba/
    // nes/snes/n64/psx have no native online; nes/snes/n64/psx use
    // lockstep netplay instead. ps2/wiiu are excluded/blocked.
}

@end
