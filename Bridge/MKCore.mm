// Mikan core bridge: Azahar (FastInterp, no JIT) + Vulkan/MoltenVK on iOS.
#import "MKCore.h"

NSString *const MKCoreDidStopNotification = @"MKCoreDidStopNotification";
#import "MKLibrary.h"
#import "MKKeysParser.h"
#import "MKPrefs.h"
#import "MKSaveArchive.h"
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <deque>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

#include "common/file_derived.h"
#include "common/file_util.h"
#include "common/logging/log.h"
#include "common/param_package.h"
#include "common/settings.h"
#include "core/cheats/cheat_base.h"
#include "core/cheats/cheats.h"
#include "core/cheats/gateway_cheat.h"
#include "core/core.h"
#include "core/frontend/applets/default_applets.h"
#include "core/frontend/applets/swkbd.h"
#include "core/frontend/camera/factory.h"
#include "core/frontend/camera/interface.h"
#include "core/frontend/emu_window.h"
#include "core/frontend/input.h"
#include "core/file_sys/cia_container.h"
#include "core/file_sys/title_metadata.h"
#include "core/hw/aes/key.h"
#include "core/hle/service/am/am.h"
#include "core/hle/service/cam/cam.h"
#include "core/loader/loader.h"
#include "core/loader/smdh.h"
#include "core/hle/service/cfg/cfg.h"
#include "core/system_titles.h"
#include "network/network.h"
#include "network/verify_user.h"
#include <ifaddrs.h>
#include <arpa/inet.h>
#include <net/if.h>
#include "video_core/gpu.h"
#include "video_core/rasterizer_interface.h"
#include "video_core/renderer_base.h"
#include <pthread.h>

// Pull the statically linked MoltenVK entry point into the binary so the
// core's RTLD_DEFAULT fallback (patch 0003) can find it.
extern "C" void* vkGetInstanceProcAddr(void*, const char*);
static void* volatile g_moltenvk_anchor = reinterpret_cast<void*>(&vkGetInstanceProcAddr);
// Core asks the frontend for the Vulkan entry point directly, because
// dlsym(RTLD_DEFAULT) cannot see symbols when the app binary is loaded
// as a bundle (e.g. LiveContainer).
extern "C" void* MikanGetVkInstanceProcAddr() {
    return reinterpret_cast<void*>(&vkGetInstanceProcAddr);
}

@interface MKCameraDelegate : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@property (nonatomic, assign) void* camera; // MikanCamera*
@end

namespace {

// ---------------------------------------------------------------- input state
struct InputState {
    std::atomic<bool> buttons[18]{};
    std::atomic<float> analog[2][2]{}; // [pad][x,y]
    std::atomic<float> accel[3]{};
    std::atomic<float> gyro[3]{};
};
InputState& State() {
    static InputState state;
    return state;
}

class ButtonDevice final : public Input::ButtonDevice {
public:
    explicit ButtonDevice(int index) : index(index) {}
    bool GetStatus() const override {
        return index >= 0 && index < 18 && State().buttons[index].load();
    }
private:
    int index;
};
class ButtonFactory final : public Input::Factory<Input::ButtonDevice> {
public:
    std::unique_ptr<Input::ButtonDevice> Create(const Common::ParamPackage& params) override {
        return std::make_unique<ButtonDevice>(params.Get("button", 0));
    }
};
class AnalogDevice final : public Input::AnalogDevice {
public:
    explicit AnalogDevice(int index) : index(index) {}
    std::tuple<float, float> GetStatus() const override {
        if (index < 0 || index > 1) return {0.f, 0.f};
        return {State().analog[index][0].load(), State().analog[index][1].load()};
    }
private:
    int index;
};
class AnalogFactory final : public Input::Factory<Input::AnalogDevice> {
public:
    std::unique_ptr<Input::AnalogDevice> Create(const Common::ParamPackage& params) override {
        return std::make_unique<AnalogDevice>(params.Get("axis", 0));
    }
};
class MotionDevice final : public Input::MotionDevice {
public:
    std::tuple<Common::Vec3<float>, Common::Vec3<float>> GetStatus() const override {
        auto& s = State();
        return {{s.accel[0].load(), s.accel[1].load(), s.accel[2].load()},
                {s.gyro[0].load(), s.gyro[1].load(), s.gyro[2].load()}};
    }
};
class MotionFactory final : public Input::Factory<Input::MotionDevice> {
public:
    std::unique_ptr<Input::MotionDevice> Create(const Common::ParamPackage&) override {
        return std::make_unique<MotionDevice>();
    }
};

// ---------------------------------------------------------------- emu window
class MikanWindow final : public Frontend::EmuWindow {
public:
    MikanWindow(CAMetalLayer* layer, float scale, bool is_secondary = false)
        : Frontend::EmuWindow(is_secondary) {
        window_info.type = Frontend::WindowSystemType::MacOS;
        window_info.render_surface = (__bridge void*)layer;
        window_info.render_surface_scale = scale;
    }
    void PollEvents() override {}
};

// ---------------------------------------------------------------- camera
// Real AVFoundation camera feeding the 3DS CAM service. Frames are
// converted to the requested size/format (YUV422 or RGB565) on demand.

// The iPhone sensor is landscape-native, so without a rotation angle the
// frames arrive sideways in portrait play (and upside down in one
// landscape direction). Track the interface orientation and rotate the
// capture connection so the image is always upright on screen. The angle
// is shared by all cameras; front/back use the same mapping and mirroring
// is handled separately (disabled; the game's CAM Flip setting applies).
static std::atomic<int> g_camera_rotation_angle{90};

static void UpdateCameraRotationAngle() {
    // Main thread only (UIKit orientation reads).
    UIInterfaceOrientation orientation = UIInterfaceOrientationUnknown;
    for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
        if ([scene isKindOfClass:UIWindowScene.class]) {
            orientation = ((UIWindowScene*)scene).interfaceOrientation;
            if (orientation != UIInterfaceOrientationUnknown) break;
        }
    }
    int angle = -1;
    switch (orientation) {
    case UIInterfaceOrientationPortrait: angle = 90; break;
    case UIInterfaceOrientationPortraitUpsideDown: angle = 270; break;
    case UIInterfaceOrientationLandscapeRight: angle = 0; break;
    case UIInterfaceOrientationLandscapeLeft: angle = 180; break;
    default: break;
    }
    if (angle < 0) {
        switch (UIDevice.currentDevice.orientation) {
        case UIDeviceOrientationPortrait: angle = 90; break;
        case UIDeviceOrientationPortraitUpsideDown: angle = 270; break;
        case UIDeviceOrientationLandscapeLeft: angle = 0; break;  // home button right
        case UIDeviceOrientationLandscapeRight: angle = 180; break;
        default: break; // face up/down: keep the last angle
        }
    }
    if (angle >= 0) g_camera_rotation_angle.store(angle);
}

static void EnsureCameraOrientationObserver() {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [UIDevice.currentDevice beginGeneratingDeviceOrientationNotifications];
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIDeviceOrientationDidChangeNotification
                        object:nil
                         queue:NSOperationQueue.mainQueue
                    usingBlock:^(__unused NSNotification* note) {
                        UpdateCameraRotationAngle();
                    }];
    });
    dispatch_async(dispatch_get_main_queue(), ^{ UpdateCameraRotationAngle(); });
}

static void ConfigureCameraConnection(AVCaptureConnection* connection) {
    if (!connection) return;
    // No mirroring from AVFoundation: the 3DS CAM Flip setting (applied in
    // ReceiveFrame) is the single source of truth, so the front camera is
    // not double-flipped.
    connection.automaticallyAdjustsVideoMirroring = NO;
    if (connection.isVideoMirroringSupported) connection.videoMirrored = NO;
    const CGFloat angle = g_camera_rotation_angle.load();
    if ([connection isVideoRotationAngleSupported:angle])
        connection.videoRotationAngle = angle;
}
class MikanCamera final : public Camera::CameraInterface {
public:
    explicit MikanCamera(bool front) : front(front) {}
    ~MikanCamera() override { StopCapture(); }

    void StartCapture() override {
        if (session) return;
        AVCaptureDevicePosition position =
            front ? AVCaptureDevicePositionFront : AVCaptureDevicePositionBack;
        AVCaptureDevice* device = [AVCaptureDevice defaultDeviceWithDeviceType:AVCaptureDeviceTypeBuiltInWideAngleCamera
                                                                     mediaType:AVMediaTypeVideo
                                                                      position:position];
        if (!device) return;
        NSError* error = nil;
        AVCaptureDeviceInput* input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
        if (!input) return;
        session = [AVCaptureSession new];
        session.sessionPreset = AVCaptureSessionPreset640x480;
        if ([session canAddInput:input]) [session addInput:input];
        output = [AVCaptureVideoDataOutput new];
        output.videoSettings = @{(NSString*)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)};
        output.alwaysDiscardsLateVideoFrames = YES;
        queue = dispatch_queue_create("mikan.camera", DISPATCH_QUEUE_SERIAL);
        [output setSampleBufferDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate>)delegate()
                                  queue:queue];
        if ([session canAddOutput:output]) [session addOutput:output];
        EnsureCameraOrientationObserver();
        ConfigureCameraConnection([output connectionWithMediaType:AVMediaTypeVideo]);
        dispatch_async(queue, ^{ [session startRunning]; });
    }
    void StopCapture() override {
        // The shared delegate holds a raw pointer to this camera; clear
        // it and stop synchronously so no frame callback can run into
        // a destroyed camera (CAM objects are recreated on state load).
        if (auto* d = (MKCameraDelegate*)delegateIfMine()) d.camera = nil;
        if (session) {
            AVCaptureSession* s = session;
            session = nil;
            output = nil;
            [s stopRunning];
        }
    }
    void SetResolution(const Service::CAM::Resolution& resolution) override {
        width = resolution.width;
        height = resolution.height;
    }
    void SetFlip(Service::CAM::Flip flip_) override { flip = flip_; }
    void SetEffect(Service::CAM::Effect) override {}
    void SetFormat(Service::CAM::OutputFormat format_) override { format = format_; }
    void SetFrameRate(Service::CAM::FrameRate) override {}
    bool IsPreviewAvailable() override { return session != nil; }

    std::vector<u16> ReceiveFrame() override {
        std::vector<u8> bgra;
        int src_w = 0, src_h = 0;
        {
            std::lock_guard lock(mutex);
            bgra = latest;
            src_w = latest_w;
            src_h = latest_h;
        }
        std::vector<u16> out(static_cast<std::size_t>(width) * height, 0);
        if (bgra.empty() || src_w == 0 || width == 0 || height == 0) return out;
        // Aspect-fill: center-crop the source to the requested aspect
        // ratio instead of stretching (e.g. 640x480 or rotated 480x640
        // source into a 400x240 request).
        const float scale = std::max(static_cast<float>(width) / src_w,
                                     static_cast<float>(height) / src_h);
        const float crop_w = width / scale;
        const float crop_h = height / scale;
        const float crop_x = (src_w - crop_w) / 2.0f;
        const float crop_y = (src_h - crop_h) / 2.0f;
        auto sample = [&](int x, int y, int& r, int& g, int& b) {
            if (flip == Service::CAM::Flip::Horizontal || flip == Service::CAM::Flip::Reverse)
                x = width - 1 - x;
            if (flip == Service::CAM::Flip::Vertical || flip == Service::CAM::Flip::Reverse)
                y = height - 1 - y;
            const int sx = std::clamp(static_cast<int>(crop_x + (x + 0.5f) / scale), 0, src_w - 1);
            const int sy = std::clamp(static_cast<int>(crop_y + (y + 0.5f) / scale), 0, src_h - 1);
            const u8* px = &bgra[(static_cast<std::size_t>(sy) * src_w + sx) * 4];
            b = px[0]; g = px[1]; r = px[2];
        };
        if (format == Service::CAM::OutputFormat::RGB565) {
            for (int y = 0; y < height; ++y)
                for (int x = 0; x < width; ++x) {
                    int r, g, b;
                    sample(x, y, r, g, b);
                    out[static_cast<std::size_t>(y) * width + x] =
                        static_cast<u16>(((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3));
                }
        } else { // YUV422 packed: Y0 U Y1 V per pair, stored as u16 words
            for (int y = 0; y < height; ++y)
                for (int x = 0; x + 1 < width; x += 2) {
                    int r0, g0, b0, r1, g1, b1;
                    sample(x, y, r0, g0, b0);
                    sample(x + 1, y, r1, g1, b1);
                    auto yuv = [](int r, int g, int b, int& yy, int& uu, int& vv) {
                        yy = ((66 * r + 129 * g + 25 * b + 128) >> 8) + 16;
                        uu = ((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128;
                        vv = ((112 * r - 94 * g - 18 * b + 128) >> 8) + 128;
                    };
                    int y0, u0, v0, y1, u1, v1;
                    yuv(r0, g0, b0, y0, u0, v0);
                    yuv(r1, g1, b1, y1, u1, v1);
                    const std::size_t base = static_cast<std::size_t>(y) * width + x;
                    out[base] = static_cast<u16>((y0 & 0xFF) | (((u0 + u1) / 2 & 0xFF) << 8));
                    out[base + 1] = static_cast<u16>((y1 & 0xFF) | (((v0 + v1) / 2 & 0xFF) << 8));
                }
        }
        return out;
    }

    void StoreFrame(const u8* data, int w, int h, std::size_t row_bytes) {
        std::lock_guard lock(mutex);
        latest_w = w;
        latest_h = h;
        latest.resize(static_cast<std::size_t>(w) * h * 4);
        for (int y = 0; y < h; ++y)
            std::memcpy(&latest[static_cast<std::size_t>(y) * w * 4],
                        data + static_cast<std::size_t>(y) * row_bytes,
                        static_cast<std::size_t>(w) * 4);
    }

private:
    id delegate(); // defined below (ObjC helper)
    id delegateIfMine();
    bool front;
    int width = 640, height = 480;
    Service::CAM::Flip flip = Service::CAM::Flip::NoFlip;
    Service::CAM::OutputFormat format = Service::CAM::OutputFormat::YUV422;
    AVCaptureSession* session = nil;
    AVCaptureVideoDataOutput* output = nil;
    dispatch_queue_t queue = nil;
    std::mutex mutex;
    std::vector<u8> latest;
    int latest_w = 0, latest_h = 0;
};

} // namespace

@implementation MKCameraDelegate
- (void)captureOutput:(AVCaptureOutput*)output
    didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
           fromConnection:(AVCaptureConnection*)connection {
    // Pick up orientation changes mid-capture (rotation applied by
    // AVFoundation to subsequent buffers).
    {
        CGFloat desired = g_camera_rotation_angle.load();
        if (![connection isVideoRotationAngleSupported:desired]) desired = connection.videoRotationAngle;
        if (fabs(connection.videoRotationAngle - desired) > 0.5)
            connection.videoRotationAngle = desired;
    }
    CVImageBufferRef buffer = CMSampleBufferGetImageBuffer(sampleBuffer);
    if (!buffer || !self.camera) return;
    CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
    auto* cam = static_cast<MikanCamera*>(self.camera);
    cam->StoreFrame(static_cast<const u8*>(CVPixelBufferGetBaseAddress(buffer)),
                    static_cast<int>(CVPixelBufferGetWidth(buffer)),
                    static_cast<int>(CVPixelBufferGetHeight(buffer)),
                    CVPixelBufferGetBytesPerRow(buffer));
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
}
@end

namespace {
namespace {
MKCameraDelegate* SharedCameraDelegate() {
    static MKCameraDelegate* shared = nil;
    if (!shared) shared = [MKCameraDelegate new];
    return shared;
}
} // namespace
id MikanCamera::delegate() {
    MKCameraDelegate* shared = SharedCameraDelegate();
    shared.camera = this;
    return shared;
}
id MikanCamera::delegateIfMine() {
    MKCameraDelegate* shared = SharedCameraDelegate();
    return shared.camera == this ? shared : nil;
}

class MikanCameraFactory final : public Camera::CameraFactory {
public:
    std::unique_ptr<Camera::CameraInterface> Create(const std::string& config,
                                                    const Service::CAM::Flip&) override {
        return std::make_unique<MikanCamera>(config == "front");
    }
    std::unique_ptr<Camera::CameraInterface> CreatePreview(const std::string& config, int, int,
                                                           const Service::CAM::Flip& flip) override {
        return Create(config, flip);
    }
};

// ---------------------------------------------------------------- keyboard
class MikanKeyboard final : public Frontend::SoftwareKeyboard {
public:
    void Execute(const Frontend::KeyboardConfig& config_) override {
        Frontend::SoftwareKeyboard::Execute(config_);
        NSString* hint = [NSString stringWithUTF8String:config.hint_text.c_str()];
        dispatch_async(dispatch_get_main_queue(), ^{
            MKCoreSession* session = MKCoreSession.sharedSession;
            if (session.onKeyboard) {
                session.onKeyboard(hint, ^(NSString* text) {
                    // button 1 = OK, 0 = cancel in Azahar's convention
                    this->Finalize(text ? text.UTF8String : "", text ? 1 : 0);
                });
            } else {
                this->Finalize("", 1);
            }
        });
    }
    void ShowError(const std::string&) override {}
};

// MoltenVK tuning. Must be set before the Vulkan instance is created.
// Synchronous queue submits were tried and hurt: vkQueueSubmit then
// blocks until the GPU finishes, and the core already waits for its
// Vulkan worker every frame (TickFrame) plus limits frames ahead of
// the GPU, so CPU and GPU could never overlap -- heavy scenes
// (battle transitions) stuttered. Async submits restore overlap;
// the core's own waits still bound latency.
void TuneMoltenVK() {
    setenv("MVK_CONFIG_FAST_MATH_ENABLED", "1", 1);
    setenv("MVK_CONFIG_SYNCHRONOUS_QUEUE_SUBMITS", "0", 1);
    setenv("MVK_CONFIG_USE_METAL_ARGUMENT_BUFFERS", "1", 1);
    setenv("MVK_CONFIG_RESUME_LOST_DEVICE", "1", 1);
    setenv("MVK_CONFIG_PREFILL_METAL_COMMAND_BUFFERS", "0", 1);
    setenv("MVK_CONFIG_LOG_LEVEL", "0", 1);
}

// ---------------------------------------------------------------- settings
// Always-maximum GPU configuration. No user-facing performance settings;
// thermal state is the only automatic step-down.
// Network::Init replaces the global Room/RoomMember, so it must run exactly
// once for the process; a second call would destroy a live room.
static void EnsureNetworkInit() {
    static std::once_flag once;
    std::call_once(once, [] {
        Network::Init();
        if (auto member = Network::GetRoomMember().lock()) {
            member->BindOnError([](const Network::RoomMember::Error& error) {
                NSString* key = nil;
                switch (error) {
                case Network::RoomMember::Error::CouldNotConnect:
                    key = @"room.error.couldNotConnect"; break;
                case Network::RoomMember::Error::NameCollision:
                    key = @"room.error.nameCollision"; break;
                case Network::RoomMember::Error::MacCollision:
                case Network::RoomMember::Error::ConsoleIdCollision:
                    key = @"room.error.idCollision"; break;
                case Network::RoomMember::Error::WrongVersion:
                    key = @"room.error.wrongVersion"; break;
                case Network::RoomMember::Error::WrongPassword:
                    key = @"room.error.wrongPassword"; break;
                case Network::RoomMember::Error::HostKicked:
                    key = @"room.error.kicked"; break;
                case Network::RoomMember::Error::LostConnection:
                    key = @"room.error.lost"; break;
                case Network::RoomMember::Error::RoomIsFull:
                    key = @"room.error.roomFull"; break;
                default:
                    key = @"room.error.unknown"; break;
                }
                NSString* message = NSLocalizedString(key, nil);
                dispatch_async(dispatch_get_main_queue(), ^{
                    [NSNotificationCenter.defaultCenter
                        postNotificationName:@"MKRoomErrorNotification"
                                      object:nil
                                    userInfo:@{@"message": message}];
                });
            });
        }
    });
}

void ApplyMaxPerformanceSettings() {
    // Core looks up every service in this map with .at(); an empty map
    // throws std::out_of_range on game start. All HLE (no LLE modules).
    for (const char* name : {"FS","PM","LDR","PXI","ERR","AC","ACT","AM","BOSS",
                             "CAM","CECD","CFG","DLP","DSP","FRD","GSP","HID",
                             "IR","MIC","MVD","NDM","NEWS","NFC","NIM","NS",
                             "NWM","PTM","QTM","CSND","HTTP","SOC","SSL","PS",
                             "PLGLDR","MCU","CDC","GPIO","I2C","MP","PDN","SPI"})
        Settings::values.lle_modules.try_emplace(name, false);
    auto& v = Settings::values;
    v.use_cpu_jit.SetValue(false);   // excluded at build time; FastInterp only
    v.use_fastinterp.SetValue(true);
    v.use_shader_jit.SetValue(false);
    v.cpu_clock_percentage.SetValue(100);
    v.is_new_3ds.SetValue(true);
    v.graphics_api.SetValue(Settings::GraphicsAPI::Vulkan);
    // Start at native 1x: at 2x every fullscreen effect (battle
    // transition blur) costs 4x the fill of 1x, and the governor's
    // warmup lock + GPU-bound gate meant it often never dropped in
    // time. Governor raises to 2x only after sustained headroom.
    v.resolution_factor.SetValue(1);
    v.antialiasing.SetValue(Settings::AntiAliasingMethod::None); // perf first
    v.async_shader_compilation.SetValue(true);
    v.async_presentation.SetValue(true);
    v.use_hw_shader.SetValue(true);
    v.use_disk_shader_cache.SetValue(true);
    v.spirv_shader_gen.SetValue(true);
    v.disable_spirv_optimizer.SetValue(true); // upstream default; optimizer slows first-run compile
    v.shaders_accurate_mul.SetValue(false); // perf first
    v.use_vsync.SetValue(true);
    v.use_display_refresh_rate_detection.SetValue(true);
    v.texture_sampling.SetValue(Settings::TextureSampling::GameControlled); // forced Linear filters every texture; game choice is cheaper
    v.texture_filter.SetValue(Settings::TextureFilter::NoFilter); // perf first
    v.use_integer_scaling.SetValue(false);
    v.disable_right_eye_render.SetValue(true);
    v.render_3d.SetValue(Settings::StereoRenderOption::Off);
    v.frame_limit.SetValue(100.0);
    v.audio_emulation.SetValue(Settings::AudioEmulation::HLE);
    v.enable_audio_stretching.SetValue(true);
    v.enable_realtime_audio.SetValue(true);
    v.volume.SetValue(1.0f);
    v.use_limit_frames_ahead_of_gpu.SetValue(false); // waits for prev frame GPU completion each frame; serializes battle effects
    v.use_skip_duplicate_frames.SetValue(true);
    // Online (Pretendo) needs LLE applets + required online LLE modules;
    // both are user toggles because they cost performance and break save
    // states. Default off = max performance.
    NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
    v.lle_applets.SetValue([defaults boolForKey:@"MKLLEApplets"]);
    v.enable_required_online_lle_modules.SetValue(
        [defaults boolForKey:@"MKOnlineLLEModules"]);
    // System region: -1 = auto (from game), 0-6 = JPN..TWN. The core
    // setting is switchable; SetValue sets the global value, which is
    // what applies unless a per-program override exists.
    NSInteger region = [defaults objectForKey:@"MKSystemRegion"]
                           ? [defaults integerForKey:@"MKSystemRegion"] : -1;
    if (region < -1 || region > 6) region = -1;
    v.region_value.SetValue((s32)region);
    v.deterministic_async_operations.SetValue(false);
    v.async_fs_operations.SetValue(true);
    v.enable_dsp_lle_jit.SetValue(false);
    v.simulate_3ds_gpu_timings.SetValue(false);
    v.delay_game_render_thread_us.SetValue(0);
    v.log_filter.SetValue("*:Critical"); // core logging costs frame time
    v.plugin_loader_enabled.SetValue(false);
    v.allow_plugin_loader.SetValue(false);
    v.custom_textures.SetValue(true); // texture packs in load/textures/<tid>/; no pack = empty scan
    v.dump_textures.SetValue(false);
    // Custom layout: the frontend places both screens exactly (see
    // setScreenLayoutTopRect:) so touch controls live in the margins
    // around them, real-hardware style, never over the gameplay.
    v.layout_option.SetValue(Settings::LayoutOption::CustomLayout);
    v.portrait_layout_option.SetValue(Settings::PortraitLayoutOption::PortraitCustomLayout);
    v.swap_screen.SetValue(false);
    // External display starts detached; the frontend selects a
    // secondary layout when an external screen connects (patch
    // 0011 gates secondary presenting on this on Apple).
    v.secondary_display_layout.SetValue(Settings::SecondaryDisplayLayout::None);
    v.upright_screen.SetValue(false);

    auto& profile = v.current_input_profile;
    for (int i = 0; i < Settings::NativeButton::NumButtons; ++i) {
        profile.buttons[i] = "button:" + std::to_string(i) + ",engine:mikan";
    }
    profile.analogs[Settings::NativeAnalog::CirclePad] = "axis:0,engine:mikan";
    profile.analogs[Settings::NativeAnalog::CStick] = "axis:1,engine:mikan";
    profile.motion_device = "engine:mikan";
    profile.touch_device = "engine:emu_window";

    v.camera_name = {"mikan", "mikan", "mikan"};
    v.camera_config = {"back", "front", "back"};
    v.camera_flip = {0, 0, 0};
}

void RegisterFactoriesOnce() {
    static std::once_flag once;
    std::call_once(once, [] {
        Input::RegisterFactory<Input::ButtonDevice>("mikan", std::make_shared<ButtonFactory>());
        Input::RegisterFactory<Input::AnalogDevice>("mikan", std::make_shared<AnalogFactory>());
        Input::RegisterFactory<Input::MotionDevice>("mikan", std::make_shared<MotionFactory>());
        Camera::RegisterFactory("mikan", std::make_unique<MikanCameraFactory>());
    });
}

// Point the core user dir at Documents/Core (Files-visible, so system
// files can be placed manually), with cheats/states symlinked into
// user-visible Documents, and keys.txt copied to sysdata when changed.
void PrepareUserDirectory() {
    MKLibrary* library = MKLibrary.sharedLibrary;
    [library prepareDirectories];
    NSFileManager* fm = NSFileManager.defaultManager;
    NSURL* core = library.coreUserDirectory;
    // Heavy one-time setup (symlinks, directory creation, backup
    // exclusion, log rotation) runs once per process. This function is
    // called from Settings cell rendering (systemTitlesInstalled /
    // homeMenuPathForRegion), so repeat calls must stay cheap: only
    // the user-path assignment and the keys check below run every time.
    static std::once_flag once;
    std::call_once(once, [&] {
        auto link = [&](NSString* name, NSURL* target) {
            NSURL* dest = [core URLByAppendingPathComponent:name];
            BOOL isDir = NO;
            if ([fm fileExistsAtPath:dest.path isDirectory:&isDir]) {
                NSString* linkTarget = [fm destinationOfSymbolicLinkAtPath:dest.path error:nil];
                if ([linkTarget isEqualToString:target.path]) return;
                if (!linkTarget && isDir) {
                    // A real directory (e.g. from an older build): move its
                    // contents into the target instead of deleting user data.
                    for (NSString* item in [fm contentsOfDirectoryAtPath:dest.path error:nil]) {
                        NSURL* from = [dest URLByAppendingPathComponent:item];
                        NSURL* to = [target URLByAppendingPathComponent:item];
                        if (![fm fileExistsAtPath:to.path])
                            [fm moveItemAtURL:from toURL:to error:nil];
                    }
                }
                [fm removeItemAtURL:dest error:nil];
            }
            [fm createSymbolicLinkAtURL:dest withDestinationURL:target error:nil];
        };
        link(@"cheats", library.cheatsDirectory);
        link(@"states", library.statesDirectory);
        std::string root = core.path.UTF8String;
        if (root.empty() || root.back() != '/') root += '/';
        FileUtil::SetUserPath(root);
        // Create every directory the core may write to (SD card, NAND,
        // extdata parents, cache, sysdata) up front so SD-card-using games
        // never hit a missing-directory failure mid-boot.
        for (auto dir : {FileUtil::UserPath::SysDataDir, FileUtil::UserPath::CacheDir,
                         FileUtil::UserPath::SDMCDir, FileUtil::UserPath::NANDDir,
                         FileUtil::UserPath::ConfigDir, FileUtil::UserPath::LoadDir,
                         FileUtil::UserPath::DumpDir, FileUtil::UserPath::LogDir}) {
            FileUtil::CreateFullPath(FileUtil::GetUserPath(dir));
        }
        // Keep regenerable cache out of iCloud backup, but leave the SD card
        // (game saves) backed up so data survives a device loss.
        NSURL* cacheDir = [NSURL fileURLWithPath:[NSString stringWithUTF8String:
            FileUtil::GetUserPath(FileUtil::UserPath::CacheDir).c_str()]];
        [cacheDir setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:nil];
        [core setResourceValue:@NO forKey:NSURLIsExcludedFromBackupKey error:nil];
        // Cap core log growth over long sessions: rotate away >5MB logs.
        NSURL* logDir = [NSURL fileURLWithPath:[NSString stringWithUTF8String:
            FileUtil::GetUserPath(FileUtil::UserPath::LogDir).c_str()]];
        for (NSURL* file in [fm contentsOfDirectoryAtURL:logDir
                              includingPropertiesForKeys:@[NSURLFileSizeKey]
                                                 options:0
                                                   error:nil]) {
            NSNumber* size = nil;
            [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
            if (size.longLongValue > 5 * 1024 * 1024)
                [fm removeItemAtURL:file error:nil];
        }
    });
    std::string root = core.path.UTF8String;
    if (root.empty() || root.back() != '/') root += '/';
    FileUtil::SetUserPath(root);
    // A manually placed sysdata/keys.txt is normalized in place first:
    // legacy/BOM/UTF-16/spacing variants parse here but would be
    // silently ignored by the core, which only reads AES entries
    // under a ":AES" header in plain UTF-8.
    [library normalizeManualKeysFileIfNeeded];
    // Copy the imported keys.txt into sysdata only when the imported
    // file changed since the last copy (fingerprint: size + mtime).
    // A manually placed/edited sysdata/keys.txt is therefore never
    // overwritten by rendering Settings or starting a game; it is
    // only replaced after the user re-imports keys. If sysdata has
    // no keys.txt at all, the imported copy is restored. This must
    // key off the imported copy existing, not hasAESKeys (which now
    // also recognises a manual sysdata file): with only a manual
    // file present there is nothing to copy, and copying from the
    // missing imported path would delete the manual file.
    if (library.hasImportedAESKeys) {
        NSURL* dest = library.sysdataKeysURL;
        NSDictionary* srcAttrs =
            [fm attributesOfItemAtPath:library.aesKeysURL.path error:nil];
        NSString* fingerprint = [NSString stringWithFormat:@"%llu-%f",
            srcAttrs.fileSize,
            srcAttrs.fileModificationDate.timeIntervalSince1970];
        NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
        BOOL destExists = [fm fileExistsAtPath:dest.path];
        if (!destExists ||
            ![fingerprint isEqualToString:
                [defaults stringForKey:@"MKKeysCopiedFingerprint"]]) {
            [fm createDirectoryAtURL:dest.URLByDeletingLastPathComponent
         withIntermediateDirectories:YES attributes:nil error:nil];
            [fm removeItemAtURL:dest error:nil];
            if ([fm copyItemAtURL:library.aesKeysURL toURL:dest error:nil])
                [defaults setObject:fingerprint
                             forKey:@"MKKeysCopiedFingerprint"];
        }
    }
}

} // namespace

@interface MKCoreSession ()
@property (nonatomic, assign) BOOL running;
@property (nonatomic, assign) uint64_t titleID;
- (void)saveNextAutoState;
- (void)serviceRewindOnEmuThread;
- (BOOL)rewindBlocked;
/// Localized reason save states are unavailable in the current
/// session (online LLE / Artic / HOME Menu / Room), nil when allowed.
- (NSString *)stateBlockedReason;
- (void)applyExternalDisplaySettings;
@end

@implementation MKCoreSession {
    std::unique_ptr<MikanWindow> _window;
    std::unique_ptr<MikanWindow> _secondaryWindow;
    CAMetalLayer* _secondaryLayer;
    CGSize _secondaryPixelSize;
    BOOL _externalEnabled;
    NSInteger _externalMode;
    std::thread _emuThread;
    std::atomic<bool> _stop;
    std::atomic<bool> _paused;
    std::atomic<bool> _loaded;
    std::atomic<bool> _stateOpPending;
    std::atomic<bool> _screenshotPending;
    // Serializes frontend core access (governor, settings, screenshot,
    // cheats) against the emu thread's RunLoop. LoadState runs inside
    // RunLoop and Shutdown(true)+Init destroys/recreates gpu, dsp,
    // kernel, services; any concurrent frontend touch of those is a
    // null/UAF deref (state-load crash at 0x8).
    std::mutex _coreAccessMutex;
    std::atomic<double> _perfSpeed, _perfGameFps, _perfFrametimeMs;
    std::atomic<double> _perfGpuMs, _perfSwapMs;
    std::atomic<double> _perfSvcMs, _perfIpcMs, _perfCpuMs;
    std::atomic<double> _perfSystemFps, _perfIpcShare, _perfTopIpcMs;
    std::atomic<int> _perfTopIpcCount;
    std::atomic<int> _perfFactor;
    // Perf stats are sampled by the emu thread itself (see RunLoop loop):
    // it holds _coreAccessMutex across each slice including the frame
    // limiter sleep, and reacquires it immediately, so a try-locking
    // governor thread (lower QoS) starves and stats stayed zero.
    std::mutex _perfStatsMutex;
    // Plain doubles, not Core::PerfStats::Results: the ObjC++ ivar
    // block rejects that declaration (CI #89: expected ';' at end of
    // declaration list, MKCore.mm:666-667). These are the only fields
    // the governor reads; the overlay uses the atomics above.
    double _latestEmulationSpeed;
    double _latestVblankInterval;
    double _latestGpuTime;
    double _latestSwapTime;
    uint64_t _statsSequence;
    // Guarded by _perfStatsMutex (written on emu thread, read on main).
    NSString* _perfTopIpcService;
    std::atomic<int> _currentFactor;
    std::atomic<int> _pendingFactor; // governor -> emu thread, 0 = none
    CGSize _pixelSize;
    BOOL _portrait;
    // Rewind ring buffer (see MKCore.h). Snapshots are whole-machine
    // CST buffers from Core::System::SaveStateBuffer, taken and
    // loaded only on the emulation thread at RunLoop slice
    // boundaries; the mutex only guards the container itself so the
    // UI can read counts from the main thread.
    std::mutex _rewindMutex;
    std::deque<NSData*> _rewindSnapshots;
    std::deque<double> _rewindTimes; // steady-clock seconds
    size_t _rewindBytes;
    std::atomic<bool> _rewindLoadPending;
    std::atomic<bool> _rewindCaptureFailed;
    std::atomic<bool> _rewindArtic;
    std::atomic<bool> _bootArtic;
    std::atomic<bool> _bootHomeMenu;
    double _nextRewindCapture; // emu thread only; 0 = unset
}

- (instancetype)init {
    if (self = [super init]) {
        _stop = false;
        _paused = false;
        _loaded = false;
        _stateOpPending = false;
        _screenshotPending = false;
        _latestEmulationSpeed = 0;
        _latestVblankInterval = 0;
        _latestGpuTime = 0;
        _latestSwapTime = 0;
        _statsSequence = 0;
        _perfSpeed = 0;
        _perfGameFps = 0;
        _perfFrametimeMs = 0;
        _perfGpuMs = 0;
        _perfSwapMs = 0;
        _perfSvcMs = 0;
        _perfIpcMs = 0;
        _perfCpuMs = 0;
        _perfSystemFps = 0;
        _perfIpcShare = 0;
        _perfTopIpcMs = 0;
        _perfTopIpcCount = 0;
        _perfFactor = 0;
        _currentFactor = 0;
        _pendingFactor = 0;
        _rewindBytes = 0;
        _rewindLoadPending = false;
        _rewindCaptureFailed = false;
        _rewindArtic = false;
        _bootArtic = false;
        _bootHomeMenu = false;
        _nextRewindCapture = 0;
        // The buffer is the largest discretionary allocation in the
        // app; under memory pressure drop the oldest half instead of
        // letting the system kill the process.
        [NSNotificationCenter.defaultCenter
            addObserver:self
               selector:@selector(rewindMemoryWarning)
                   name:UIApplicationDidReceiveMemoryWarningNotification
                 object:nil];
    }
    return self;
}

+ (instancetype)sharedSession {
    static MKCoreSession* shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [MKCoreSession new]; });
    return shared;
}

- (BOOL)startWithGameURL:(NSURL*)url
              metalLayer:(CAMetalLayer*)layer
               pixelSize:(CGSize)pixelSize
                   error:(NSString**)error {
    return [self startWithBootPath:url.path metalLayer:layer pixelSize:pixelSize error:error];
}

- (BOOL)startWithBootPath:(NSString*)bootPath
               metalLayer:(CAMetalLayer*)layer
                pixelSize:(CGSize)pixelSize
                    error:(NSString**)error {
    if (self.running) [self stop];
    (void)g_moltenvk_anchor;
    RegisterFactoriesOnce();
    PrepareUserDirectory();
    TuneMoltenVK();
    ApplyMaxPerformanceSettings();
    EnsureNetworkInit();

    auto& system = Core::System::GetInstance();
    Frontend::RegisterDefaultApplets(system);
    system.RegisterSoftwareKeyboard(std::make_shared<MikanKeyboard>());
    system.RegisterMicPermissionCheck([] {
        return AVAudioSession.sharedInstance.recordPermission == AVAudioSessionRecordPermissionGranted;
    });
    [AVAudioSession.sharedInstance requestRecordPermission:^(BOOL granted) { (void)granted; }];
    if ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo] ==
        AVAuthorizationStatusNotDetermined) {
        [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo
                                 completionHandler:^(BOOL granted) { (void)granted; }];
    }

    _pixelSize = pixelSize;
    _portrait = pixelSize.height > pixelSize.width;
    _window = std::make_unique<MikanWindow>(layer, (float)layer.contentsScale);
    _window->UpdateCurrentFramebufferLayout((unsigned)pixelSize.width,
                                            (unsigned)pixelSize.height, _portrait);
    // Secondary (external display) window: created for every
    // session so an external screen can connect mid-game. It only
    // presents while a secondary layout is selected; the layer is
    // kept across sessions and attached to the external window by
    // MKExternalDisplay while connected.
    CAMetalLayer* secondaryLayer = self.secondaryMetalLayer;
    if (_secondaryPixelSize.width <= 0)
        _secondaryPixelSize = CGSizeMake(1280, 720);
    _secondaryWindow = std::make_unique<MikanWindow>(
        secondaryLayer, (float)secondaryLayer.contentsScale, true);
    _secondaryWindow->UpdateCurrentFramebufferLayout(
        (unsigned)_secondaryPixelSize.width,
        (unsigned)_secondaryPixelSize.height,
        _secondaryPixelSize.height > _secondaryPixelSize.width);
    if (_externalEnabled)
        [self applyExternalDisplaySettings];
    _stop = false;
    _paused = false;
    _loaded = false;
    _stateOpPending = false;
    _screenshotPending = false;
    [self clearRewindBuffer];
    _rewindLoadPending = false;
    _rewindCaptureFailed = false;
    // Artic loader: SupportsSaveStates() is false, so no snapshots.
    _rewindArtic = [bootPath hasPrefix:@"articin"];
    _bootArtic = _rewindArtic.load();
    // HOME Menu boots from the installed system title
    // (nand/.../title/00040030/<region>/content/*.app).
    _bootHomeMenu = [bootPath containsString:@"/title/00040030/"];
    _nextRewindCapture = 0;
    self.running = YES;
    self.titleID = [MKCoreSession titleIDForGameURL:[NSURL fileURLWithPath:bootPath]];

    std::string path = bootPath.UTF8String;
    __weak MKCoreSession* weakSelf = self;
    _emuThread = std::thread([weakSelf, path] {
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
        MKCoreSession* self_ = weakSelf;
        try {
        auto& system = Core::System::GetInstance();
        auto result = system.Load(*self_->_window, path,
                                  self_->_secondaryWindow.get());
        if (result != Core::System::ResultStatus::Success) {
            std::string details = system.GetStatusDetails();
            if (result == Core::System::ResultStatus::ErrorLoader_ErrorEncrypted) {
                details = MKLibrary.sharedLibrary.hasAESKeys
                    ? NSLocalizedString(@"error.encrypted.badKeys", nil).UTF8String
                    : NSLocalizedString(@"error.encrypted.noKeys", nil).UTF8String;
            } else if (result == Core::System::ResultStatus::ErrorLoader_ErrorInvalidFormat) {
                details = NSLocalizedString(@"error.invalidFormat", nil).UTF8String;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                MKCoreSession* s = weakSelf;
                if (!s) return;
                s.running = NO;
                if (s.onError) {
                    s.onError(details.empty()
                                  ? NSLocalizedString(@"error.loadFailed", nil)
                                  : [NSString stringWithUTF8String:details.c_str()]);
                }
            });
            self_->_loaded = false;
            {
                std::lock_guard<std::mutex> lock(self_->_coreAccessMutex);
                try { system.Shutdown(); } catch (...) {}
            }
            return;
        }
        self_->_loaded = true;
        {
            u32 f = system.GPU().Renderer().GetResolutionScaleFactor();
            if (f == 0) f = 1;
            self_->_currentFactor = (int)f;
            self_->_perfFactor = (int)f;
            self_->_pendingFactor = 0;
        }
        u64 pid = 0;
        if (system.GetAppLoader().ReadProgramId(pid) == Loader::ResultStatus::Success) {
            dispatch_async(dispatch_get_main_queue(), ^{ weakSelf.titleID = pid; });
            system.GPU().ApplyPerProgramSettings(pid);
        }
        // Pre-compile cached shaders/pipelines before the first frame,
        // on the emu thread like official Azahar. A detached thread
        // raced renderer destruction on state load (raw rasterizer
        // pointer) and concurrent rendering.
        try {
            auto* rasterizer = system.GPU().Renderer().Rasterizer();
            if (rasterizer) {
                rasterizer->LoadDefaultDiskResources(
                    self_->_stop,
                    [](VideoCore::LoadCallbackStage, std::size_t, std::size_t,
                       const std::string&) {});
            }
        } catch (...) {}
        // Adaptive resolution governor: keep full speed on low-end devices
        // by stepping the internal resolution down only when emulation
        // speed actually drops (or the device is thermally throttling),
        // and back up when there is headroom. No user settings.
        std::thread([self_] {
            pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
            u32 factor = (u32)self_->_currentFactor.load();
            if (factor == 0) factor = 1;
            // Cap by drawable: 3DS top screen is 240px tall; beyond the
            // drawable height there is no visible gain, only GPU cost.
            double shortEdge = std::min(self_->_pixelSize.width, self_->_pixelSize.height);
            u32 initial = (u32)std::max(1.0, std::round(shortEdge / 240.0));
            if (initial > 4) initial = 4;
            // Phone-class GPUs (SE: 750px short edge) cannot hold 3x in
            // heavy scenes; stepping up to 3x then crashing down causes
            // the visible slowdown. Cap phones at 2x, iPads keep more.
            if (shortEdge <= 900 && initial > 2) initial = 2;
            int goodTicks = 0;
            int badTicks = 0;
            int autoSaveTicks = 0;
            int autoSaveDeferred = 0;
            int cooldownTicks = 0; // no raise for a while after a drop
            int sessionTicks = 0;  // 500ms ticks since load (warmup lock)
            int dropCount = 0;
            u32 sessionCap = initial; // ratchets down after repeated drops
            while (!self_->_stop.load()) {
                std::this_thread::sleep_for(std::chrono::milliseconds(500));
                if (!self_->_loaded.load() || self_->_paused.load()) continue;
                // Stats come from the emu thread (single consumer of
                // GetAndResetPerfStats); never touch core objects here.
                factor = (u32)self_->_currentFactor.load();
                if (factor == 0) factor = 1;
                // Auto state save every ~60s, rotating through the auto
                // slots (6-10, oldest overwritten) so a crash loses at
                // most a minute and older points stay loadable. Manual
                // slots 1-5 are never touched. Default on; Settings
                // toggle. Goes through saveStateSlot: so the thumbnail
                // is captured and a manual operation is never collided
                // with (the core rejects overlapping save/load).
                Core::PerfStats::Results stats{};
                {
                    std::lock_guard<std::mutex> lock(self_->_perfStatsMutex);
                    stats.emulation_speed = self_->_latestEmulationSpeed;
                    stats.time_vblank_interval = self_->_latestVblankInterval;
                    stats.time_gpu = self_->_latestGpuTime;
                    stats.time_swap = self_->_latestSwapTime;
                }
                if (++autoSaveTicks >= 120) {
                    // Saving serializes on the emu thread and hitches;
                    // defer while the game is already struggling (movie /
                    // heavy scene), up to 30s, then save anyway.
                    bool struggling = stats.emulation_speed > 0 &&
                                      stats.emulation_speed < 0.99;
                    if (struggling && autoSaveDeferred < 60) {
                        autoSaveTicks = 119; // retry next tick
                        ++autoSaveDeferred;
                    } else {
                        autoSaveTicks = 0;
                        autoSaveDeferred = 0;
                        NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
                        BOOL enabled = [defaults objectForKey:@"MKAutoStateSave"]
                                           ? [defaults boolForKey:@"MKAutoStateSave"]
                                           : YES;
                        // No auto-save while online LLE is on, in a
                        // Room, or during Artic / HOME Menu sessions:
                        // save states do not work there and the core
                        // would only fail (or worse, half-write).
                        if (enabled && !self_->_stop.load() &&
                            !self_->_stateOpPending.load() &&
                            ![self_ stateBlockedReason]) {
                            MKCoreSession* session = self_;
                            dispatch_async(dispatch_get_main_queue(), ^{
                                [session saveNextAutoState];
                            });
                        }
                    }
                }
                ++sessionTicks;
                NSProcessInfoThermalState thermal = NSProcessInfo.processInfo.thermalState;
                u32 cap = std::min(initial, sessionCap);
                if (thermal == NSProcessInfoThermalStateSerious) cap = std::min(cap, 2u);
                if (thermal == NSProcessInfoThermalStateCritical) cap = 1;
                if (cooldownTicks > 0) --cooldownTicks;
                u32 next = factor;
                bool bad = stats.emulation_speed > 0 &&
                           stats.emulation_speed < 0.97;
                bool hardBad = stats.emulation_speed > 0 &&
                               stats.emulation_speed < 0.85;
                if (bad) ++badTicks; else badTicks = 0;
                // Every resolution change reallocates framebuffers and
                // reloads pipelines (ApplySettings), i.e. a hitch of its
                // own. A single 500ms dip (texture upload while moving)
                // must not trigger it: require 1s sustained, unless the
                // drop is severe. Thermal over-cap drops immediately.
                // A compile burst (battle start) dips speed for one
                // tick; dropping resolution then adds an ApplySettings
                // hitch on top. Only catastrophic drops act instantly.
                bool catastrophic = stats.emulation_speed > 0 &&
                                    stats.emulation_speed < 0.6;
                // Resolution only helps when the GPU side is the
                // bottleneck. time_gpu is CPU time in GPU command
                // processing, time_swap includes waiting for the host
                // GPU. In CPU-bound scenes (battle transition logic,
                // FastInterp) dropping resolution just adds an
                // ApplySettings hitch and loses quality for nothing.
                double gpuShare = stats.time_vblank_interval > 0
                    ? (stats.time_gpu + stats.time_swap) /
                          stats.time_vblank_interval
                    : 0;
                bool gpuBound = gpuShare > 0.45;
                // Warmup lock: no resolution change in the first 15s
                // (shader/texture compile bursts dip speed and a
                // change would add an ApplySettings hitch on top),
                // except thermal over-cap or catastrophic drops.
                bool warmup = sessionTicks < 30;
                // Catastrophic drops bypass warmup/sustained checks
                // only when GPU-bound: a CPU-bound collapse (battle
                // transition, gpu/swap near zero on device) gains
                // nothing from lower resolution and ApplySettings
                // adds its own hitch mid-transition.
                if (factor > cap || (catastrophic && gpuBound) ||
                    (!warmup && gpuBound &&
                     ((hardBad && badTicks >= 1) ||
                      (bad && badTicks >= 2)))) {
                    u32 drop = hardBad ? (factor > 1 ? factor - 1 : 1) : 1;
                    next = factor > drop ? factor - drop : 1;
                    if (next > cap) next = cap;
                    goodTicks = 0;
                    badTicks = 0;
                    if (next < factor) {
                        ++dropCount;
                        cooldownTicks = 60; // 30s before any raise
                        // Repeated drops: this device/game cannot hold
                        // the higher factor; lock the session cap so it
                        // stops flapping 2x<->1x during movement.
                        if (dropCount >= 2 && next < sessionCap)
                            sessionCap = next;
                    }
                } else if (stats.emulation_speed > 0.995 && factor < cap &&
                           cooldownTicks == 0) {
                    // Raise only after 10s of sustained headroom.
                    if (++goodTicks >= 20) { ++next; goodTicks = 0; }
                } else {
                    goodTicks = 0;
                }
                if (next != factor && self_->_loaded.load() &&
                    !self_->_stop.load()) {
                    // Applied by the emu thread at a slice boundary:
                    // ApplySettings from here would race LoadState's
                    // renderer teardown inside RunLoop.
                    self_->_pendingFactor = (int)next;
                    factor = next;
                }
            }
        }).detach();
        auto lastStatsSample = std::chrono::steady_clock::now();
        while (!self_->_stop.load()) {
            if (self_->_paused.load()) {
                std::this_thread::sleep_for(std::chrono::milliseconds(50));
                continue;
            }
            {
                // LoadState (Shutdown+Init+deserialize) happens inside
                // RunLoop; hold the core mutex so no frontend thread
                // touches gpu/dsp/kernel while they are destroyed.
                std::lock_guard<std::mutex> lock(self_->_coreAccessMutex);
                result = system.RunLoop();
                if (result == Core::System::ResultStatus::Success) {
                    // Governor-requested resolution change, applied
                    // here where core access is safe.
                    int pending = self_->_pendingFactor.exchange(0);
                    if (pending > 0 && pending != self_->_currentFactor.load()) {
                        Settings::values.resolution_factor.SetValue((u32)pending);
                        system.ApplySettings();
                        // ApplySettings recomputes layout with
                        // portrait=false (core default); restore ours.
                        if (self_->_window)
                            self_->_window->UpdateCurrentFramebufferLayout(
                                (unsigned)self_->_pixelSize.width,
                                (unsigned)self_->_pixelSize.height,
                                self_->_portrait);
                        self_->_currentFactor = pending;
                        self_->_perfFactor = pending;
                    }
                    // Rewind snapshot capture / step-back load, on
                    // the emu thread at a slice boundary under the
                    // core mutex (LoadStateBuffer destroys/recreates
                    // gpu/dsp/kernel like LoadState does).
                    [self_ serviceRewindOnEmuThread];
                    // Perf sampling on the emu thread ~2Hz: the sole
                    // consumer of GetAndResetPerfStats, feeding both
                    // the overlay atomics and the governor.
                    auto now = std::chrono::steady_clock::now();
                    if (now - lastStatsSample >= std::chrono::milliseconds(500)) {
                        lastStatsSample = now;
                        auto stats = system.GetAndResetPerfStats();
                        self_->_perfSpeed = stats.emulation_speed;
                        self_->_perfGameFps = stats.game_fps;
                        self_->_perfFrametimeMs = stats.time_vblank_interval * 1000.0;
                        self_->_perfGpuMs = stats.time_gpu * 1000.0;
                        self_->_perfSwapMs = stats.time_swap * 1000.0;
                        // CPU breakdown: svc = HLE SVC excl. IPC/GPU,
                        // ipc = IPC excl. GPU, cpu = remaining (guest
                        // FastInterp execution; frame-limiter sleep is
                        // outside Begin/EndSystemFrame accounting).
                        self_->_perfSvcMs = stats.time_hle_svc * 1000.0;
                        self_->_perfIpcMs = stats.time_hle_ipc * 1000.0;
                        self_->_perfCpuMs = stats.time_remaining * 1000.0;
                        // Raw diagnostics (patch 0008): per-frame fields
                        // divide by completed system frames, but IPC
                        // handler time accumulates even while no frame
                        // completes (battle-transition loading), which
                        // is how cpu went to -147.5 with ipc 174.9.
                        // ipcShare is against wall time; topIpc names
                        // the service consuming it.
                        self_->_perfSystemFps = stats.system_fps;
                        self_->_perfIpcShare = stats.ipc_wall_share;
                        self_->_perfTopIpcMs = stats.top_ipc_time_per_frame * 1000.0;
                        self_->_perfTopIpcCount = (int)stats.top_ipc_count;
                        if (self_->_perfFactor.load() == 0)
                            self_->_perfFactor = self_->_currentFactor.load();
                        std::lock_guard<std::mutex> statsLock(self_->_perfStatsMutex);
                        self_->_perfTopIpcService =
                            [NSString stringWithUTF8String:stats.top_ipc_service.c_str()];
                        self_->_latestEmulationSpeed = stats.emulation_speed;
                        self_->_latestVblankInterval = stats.time_vblank_interval;
                        self_->_latestGpuTime = stats.time_gpu;
                        self_->_latestSwapTime = stats.time_swap;
                        ++self_->_statsSequence;
                    }
                }
            }
            if (result == Core::System::ResultStatus::ShutdownRequested) break;
            if (result == Core::System::ResultStatus::ErrorSavestate ||
                result == Core::System::ResultStatus::ErrorSavestateBuildMismatch) {
                // Official frontends treat this as a warning and keep
                // playing; breaking here shut the game down (and raced
                // the present thread into the destroyed renderer).
                std::string details = system.GetStatusDetails();
                self_->_stateOpPending = false;
                dispatch_async(dispatch_get_main_queue(), ^{
                    MKCoreSession* s = weakSelf;
                    if (s && s.onStateError)
                        s.onStateError(details.empty()
                            ? NSLocalizedString(@"state.error.failed", nil)
                            : [NSString stringWithUTF8String:details.c_str()]);
                });
                continue;
            }
            if (result != Core::System::ResultStatus::Success) {
                std::string details = system.GetStatusDetails();
                dispatch_async(dispatch_get_main_queue(), ^{
                    MKCoreSession* s = weakSelf;
                    if (s && s.onError && !details.empty())
                        s.onError([NSString stringWithUTF8String:details.c_str()]);
                });
                break;
            }
        }
        self_->_loaded = false;
        {
            std::lock_guard<std::mutex> lock(self_->_coreAccessMutex);
            system.Shutdown();
        }
        } catch (const std::exception& e) {
            // Never let a core exception abort the app: surface it.
            self_->_loaded = false;
            {
                std::lock_guard<std::mutex> lock(self_->_coreAccessMutex);
                try { Core::System::GetInstance().Shutdown(); } catch (...) {}
            }
            std::string message = e.what();
            dispatch_async(dispatch_get_main_queue(), ^{
                MKCoreSession* s = weakSelf;
                if (s && s.onError)
                    s.onError([NSString stringWithUTF8String:message.c_str()]);
            });
        } catch (...) {
            self_->_loaded = false;
            {
                std::lock_guard<std::mutex> lock(self_->_coreAccessMutex);
                try { Core::System::GetInstance().Shutdown(); } catch (...) {}
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                MKCoreSession* s = weakSelf;
                if (s && s.onError) s.onError(NSLocalizedString(@"error.loadFailed", nil));
            });
        }
        self_->_loaded = false;
        dispatch_async(dispatch_get_main_queue(), ^{
            weakSelf.running = NO;
            [NSNotificationCenter.defaultCenter
                postNotificationName:MKCoreDidStopNotification object:nil];
        });
    });

    // No present thread: Vulkan TryPresent is a no-op in the core (it
    // presents on its own thread via async_presentation), and calling
    // GPU().Renderer() every 16ms raced LoadState's renderer teardown
    // (null deref at 0x8). Official Azahar's Vulkan frontend has none.
    return YES;
}

- (void)stop {
    if (!_emuThread.joinable()) {
        self.running = NO;
        return;
    }
    // Stop presenting to the external display before teardown.
    Settings::values.secondary_display_layout.SetValue(
        Settings::SecondaryDisplayLayout::None);
    _externalEnabled = NO;
    _stop = true;
    _loaded = false;
    _paused = false;
    _stateOpPending = false;
    Core::System::GetInstance().RequestShutdown();
    if (_emuThread.joinable()) _emuThread.join();
    _secondaryWindow.reset();
    _window.reset();
    self.running = NO;
    [self clearRewindBuffer];
    _rewindLoadPending = false;
    if (_bootArtic.load() || _bootHomeMenu.load()) {
        // System files may have been installed/changed by this
        // session; cached validation must not go stale.
        [MKCoreSession invalidateSystemTitlesCache];
        [MKLibrary.sharedLibrary invalidateSystemFileCache];
    }
    _bootArtic = false;
    _bootHomeMenu = false;
    for (auto& button : State().buttons) button = false;
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter
            postNotificationName:MKCoreDidStopNotification object:nil];
    });
}

- (void)setPaused:(BOOL)paused { _paused = paused; }

- (void)resizeToPixelSize:(CGSize)pixelSize portrait:(BOOL)portrait {
    _pixelSize = pixelSize;
    _portrait = portrait;
    if (_window) {
        _window->UpdateCurrentFramebufferLayout((unsigned)pixelSize.width,
                                                (unsigned)pixelSize.height, portrait);
    }
}

- (CAMetalLayer*)secondaryMetalLayer {
    if (!_secondaryLayer) {
        _secondaryLayer = [CAMetalLayer layer];
        _secondaryLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
        _secondaryLayer.framebufferOnly = YES;
        _secondaryLayer.contentsScale = 1;
        _secondaryLayer.maximumDrawableCount = 3;
        _secondaryLayer.drawableSize = CGSizeMake(1280, 720);
        _secondaryLayer.backgroundColor = UIColor.blackColor.CGColor;
    }
    return _secondaryLayer;
}

- (BOOL)externalDisplayActive { return _externalEnabled; }

- (void)applyExternalDisplaySettings {
    Settings::values.secondary_display_layout.SetValue(
        !_externalEnabled
            ? Settings::SecondaryDisplayLayout::None
            : (_externalMode == MKExternalDisplayModeBothScreens
                   ? Settings::SecondaryDisplayLayout::SideBySide
                   : Settings::SecondaryDisplayLayout::TopScreenOnly));
    if (_secondaryWindow && _secondaryPixelSize.width > 0) {
        _secondaryWindow->UpdateCurrentFramebufferLayout(
            (unsigned)_secondaryPixelSize.width,
            (unsigned)_secondaryPixelSize.height,
            _secondaryPixelSize.height > _secondaryPixelSize.width);
    }
}

- (void)setExternalDisplayEnabled:(BOOL)enabled
                        pixelSize:(CGSize)pixelSize
                             mode:(MKExternalDisplayMode)mode {
    _externalEnabled = enabled;
    _externalMode = mode;
    if (pixelSize.width > 0 && pixelSize.height > 0)
        _secondaryPixelSize = pixelSize;
    [self applyExternalDisplaySettings];
}

- (void)resizeExternalDisplayToPixelSize:(CGSize)pixelSize {
    if (pixelSize.width <= 0 || pixelSize.height <= 0) return;
    _secondaryPixelSize = pixelSize;
    if (_externalEnabled) [self applyExternalDisplaySettings];
}

- (void)setScreenLayoutTopRect:(CGRect)topRect
                    bottomRect:(CGRect)bottomRect
                      portrait:(BOOL)portrait {
    auto& v = Settings::values;
    auto clamp16 = [](CGFloat value) {
        return (u16)std::max<CGFloat>(0, std::min<CGFloat>(65535, std::round(value)));
    };
    if (portrait) {
        v.custom_portrait_top_x.SetValue(clamp16(topRect.origin.x));
        v.custom_portrait_top_y.SetValue(clamp16(topRect.origin.y));
        v.custom_portrait_top_width.SetValue(clamp16(topRect.size.width));
        v.custom_portrait_top_height.SetValue(clamp16(topRect.size.height));
        v.custom_portrait_bottom_x.SetValue(clamp16(bottomRect.origin.x));
        v.custom_portrait_bottom_y.SetValue(clamp16(bottomRect.origin.y));
        v.custom_portrait_bottom_width.SetValue(clamp16(bottomRect.size.width));
        v.custom_portrait_bottom_height.SetValue(clamp16(bottomRect.size.height));
    } else {
        v.custom_top_x.SetValue(clamp16(topRect.origin.x));
        v.custom_top_y.SetValue(clamp16(topRect.origin.y));
        v.custom_top_width.SetValue(clamp16(topRect.size.width));
        v.custom_top_height.SetValue(clamp16(topRect.size.height));
        v.custom_bottom_x.SetValue(clamp16(bottomRect.origin.x));
        v.custom_bottom_y.SetValue(clamp16(bottomRect.origin.y));
        v.custom_bottom_width.SetValue(clamp16(bottomRect.size.width));
        v.custom_bottom_height.SetValue(clamp16(bottomRect.size.height));
    }
}

- (void)setButton:(MKButton)button pressed:(BOOL)pressed {
    if (button >= 0 && button < MKButtonCount) State().buttons[button] = pressed;
}
- (void)setAnalog:(NSInteger)index x:(float)x y:(float)y {
    if (index < 0 || index > 1) return;
    State().analog[index][0] = x;
    State().analog[index][1] = y;
}
- (void)setMotionAccelX:(float)ax y:(float)ay z:(float)az
                  gyroX:(float)gx gyroY:(float)gy gyroZ:(float)gz {
    State().accel[0] = ax; State().accel[1] = ay; State().accel[2] = az;
    State().gyro[0] = gx; State().gyro[1] = gy; State().gyro[2] = gz;
}
- (void)touchBeganAtPoint:(CGPoint)point {
    if (_window) _window->TouchPressed((unsigned)point.x, (unsigned)point.y);
}
- (void)touchMovedAtPoint:(CGPoint)point {
    if (_window) _window->TouchMoved((unsigned)point.x, (unsigned)point.y);
}
- (void)touchEnded {
    if (_window) _window->TouchReleased();
}
- (CGSize)framebufferSize {
    if (!_window) return CGSizeZero;
    const auto& layout = _window->GetFramebufferLayout();
    return CGSizeMake(layout.width, layout.height);
}
- (CGRect)bottomScreenRect {
    if (!_window) return CGRectZero;
    const auto& rect = _window->GetFramebufferLayout().bottom_screen;
    return CGRectMake(rect.left, rect.top, rect.GetWidth(), rect.GetHeight());
}

// ---------------------------------------------------------------- states
// Core state files: states/<titleID %016X>.<slot %02d>.cst (256-byte
// CST header + zstd payload). Thumbnails live next to them as .png.
// Manual slots 1-5, auto-save rotation slots 6-10; slot 0 unused.
static NSURL* StateFileURL(uint64_t titleID, NSInteger slot, NSString* ext) {
    if (!titleID || slot < 0 || slot > 10) return nil;
    NSString* name = [NSString stringWithFormat:@"%016llX.%02ld.%@",
                      (unsigned long long)titleID, (long)slot, ext];
    return [MKLibrary.sharedLibrary.statesDirectory
        URLByAppendingPathComponent:name];
}

// Validate the CST header the same way the core does (magic + program
// id), so an empty/corrupt/foreign slot is rejected in the frontend
// instead of reaching LoadState.
static MKStateSlotStatus StateSlotStatus(uint64_t titleID, NSInteger slot,
                                         NSDate** dateOut) {
    NSURL* url = StateFileURL(titleID, slot, @"cst");
    if (!url) return MKStateSlotEmpty;
    NSFileManager* fm = NSFileManager.defaultManager;
    NSDictionary* attrs = [fm attributesOfItemAtPath:url.path error:nil];
    if (!attrs) return MKStateSlotEmpty;
    if (dateOut) *dateOut = attrs[NSFileModificationDate];
    if ([attrs[NSFileSize] unsignedLongLongValue] <= 256)
        return MKStateSlotInvalid;
    NSFileHandle* handle = [NSFileHandle fileHandleForReadingAtPath:url.path];
    NSData* header = [handle readDataOfLength:256];
    [handle closeFile];
    if (header.length < 256) return MKStateSlotInvalid;
    const uint8_t* bytes = (const uint8_t*)header.bytes;
    if (bytes[0] != 'C' || bytes[1] != 'S' || bytes[2] != 'T' ||
        bytes[3] != 0x1B)
        return MKStateSlotInvalid;
    uint64_t programID = 0;
    std::memcpy(&programID, bytes + 4, sizeof(programID));
    if (programID != titleID) return MKStateSlotInvalid;
    // Header creation time (u64 LE seconds at offset 32) beats mtime:
    // it survives file copies.
    uint64_t created = 0;
    std::memcpy(&created, bytes + 32, sizeof(created));
    if (dateOut && created > 0 && created < 4102444800ULL)
        *dateOut = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)created];
    return MKStateSlotReady;
}

+ (NSArray<NSNumber*>*)manualStateSlotNumbers {
    return @[@1, @2, @3, @4, @5];
}
+ (NSArray<NSNumber*>*)autoStateSlotNumbers {
    return @[@6, @7, @8, @9, @10];
}
- (MKStateSlotStatus)stateSlotStatus:(NSInteger)slot {
    return StateSlotStatus(self.titleID, slot, nullptr);
}
- (NSDate*)stateDateForSlot:(NSInteger)slot {
    NSDate* date = nil;
    return StateSlotStatus(self.titleID, slot, &date) == MKStateSlotEmpty
               ? nil
               : date;
}
- (UIImage*)stateThumbnailForSlot:(NSInteger)slot {
    NSURL* url = StateFileURL(self.titleID, slot, @"png");
    if (!url) return nil;
    return [UIImage imageWithContentsOfFile:url.path];
}

// Rotation target: first empty auto slot, otherwise the oldest.
- (void)saveNextAutoState {
    if (!_loaded.load() || _stop.load() || _paused.load()) return;
    if ([self stateBlockedReason]) return;
    NSInteger target = 10;
    NSDate* oldest = nil;
    for (NSNumber* number in MKCoreSession.autoStateSlotNumbers) {
        NSDate* date = nil;
        MKStateSlotStatus status =
            StateSlotStatus(self.titleID, number.integerValue, &date);
        if (status == MKStateSlotEmpty) { target = number.integerValue; oldest = nil; break; }
        if (!oldest || (date && [date compare:oldest] == NSOrderedAscending)) {
            oldest = date;
            target = number.integerValue;
        }
    }
    [self saveStateSlot:target error:nil];
}

- (NSString*)stateBlockedReason {
    if (_bootArtic.load())
        return NSLocalizedString(@"state.error.artic", nil);
    if (_bootHomeMenu.load())
        return NSLocalizedString(@"state.error.homeMenu", nil);
    if ([MKCoreSession onlineLLEEnabled])
        return NSLocalizedString(@"state.error.onlineLLE", nil);
    if (self.roomState != MKRoomStateIdle)
        return NSLocalizedString(@"state.error.room", nil);
    return nil;
}

- (BOOL)articSession { return _bootArtic.load(); }
- (BOOL)homeMenuSession { return _bootHomeMenu.load(); }

+ (BOOL)onlineLLEEnabled {
    NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
    return [defaults boolForKey:@"MKLLEApplets"] ||
           [defaults boolForKey:@"MKOnlineLLEModules"];
}

+ (NSInteger)systemRegion {
    NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
    NSInteger region = [defaults objectForKey:@"MKSystemRegion"]
                           ? [defaults integerForKey:@"MKSystemRegion"] : -1;
    return (region < -1 || region > 6) ? -1 : region;
}

+ (void)setSystemRegion:(NSInteger)region {
    if (region < -1 || region > 6) region = -1;
    [NSUserDefaults.standardUserDefaults setInteger:region
                                             forKey:@"MKSystemRegion"];
}

- (BOOL)saveStateSlot:(NSInteger)slot error:(NSString**)error {
    auto fail = [&](NSString* key) {
        if (error) *error = NSLocalizedString(key, nil);
        return NO;
    };
    if (NSString* reason = [self stateBlockedReason]) {
        if (error) *error = reason;
        return NO;
    }
    if (slot < 1 || slot > 10 || !_loaded.load() || !self.titleID)
        return fail(@"state.error.notReady");
    bool expected = false;
    if (!_stateOpPending.compare_exchange_strong(expected, true))
        return fail(@"state.error.busy");
    NSURL* stateURL = StateFileURL(self.titleID, slot, @"cst");
    NSDate* before = [NSFileManager.defaultManager
        attributesOfItemAtPath:stateURL.path error:nil][NSFileModificationDate];
    uint64_t titleID = self.titleID;
    __weak MKCoreSession* weakSelf = self;
    // Capture first (needs a rendered frame, so the game must be
    // running, not paused in the menu), then ask the core to save.
    // The thumbnail is only written once the state file actually
    // changes, so a failed save never leaves a mismatched image.
    [self captureScreenshotWithCompletion:^(UIImage* image) {
        MKCoreSession* session = weakSelf;
        if (!session || !session->_loaded.load() || session->_stop.load()) {
            if (session) session->_stateOpPending = false;
            return;
        }
        if (!Core::System::GetInstance().SendSignal(
                Core::System::Signal::Save, (u32)slot)) {
            session->_stateOpPending = false;
            if (session.onStateError)
                session.onStateError(NSLocalizedString(@"state.error.busy", nil));
            return;
        }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSURL* url = StateFileURL(titleID, slot, @"cst");
            NSURL* thumbURL = StateFileURL(titleID, slot, @"png");
            for (int i = 0; i < 100; ++i) {
                [NSThread sleepForTimeInterval:0.1];
                MKCoreSession* s = weakSelf;
                if (!s || s->_stop.load()) break;
                NSDate* after = [NSFileManager.defaultManager
                    attributesOfItemAtPath:url.path
                                     error:nil][NSFileModificationDate];
                BOOL changed = after && (!before ||
                    [after compare:before] == NSOrderedDescending);
                if (changed &&
                    StateSlotStatus(titleID, slot, nullptr) ==
                        MKStateSlotReady) {
                    if (image) {
                        // Downscale: full-frame PNGs are megabytes.
                        CGFloat scale = MIN(1.0, 360.0 / MAX(image.size.width,
                                                             image.size.height));
                        CGSize size = CGSizeMake(image.size.width * scale,
                                                 image.size.height * scale);
                        UIGraphicsImageRenderer* renderer =
                            [[UIGraphicsImageRenderer alloc] initWithSize:size];
                        UIImage* thumb = [renderer
                            imageWithActions:^(UIGraphicsImageRendererContext* ctx) {
                                [image drawInRect:CGRectMake(0, 0, size.width,
                                                             size.height)];
                            }];
                        [UIImagePNGRepresentation(thumb) writeToURL:thumbURL
                                                         atomically:YES];
                    } else {
                        // No fresh image: drop the stale one rather
                        // than show a screenshot of another moment.
                        [NSFileManager.defaultManager removeItemAtURL:thumbURL
                                                                error:nil];
                    }
                    break;
                }
            }
            MKCoreSession* s = weakSelf;
            if (s) s->_stateOpPending = false;
        });
    }];
    return YES;
}

- (BOOL)loadStateSlot:(NSInteger)slot error:(NSString**)error {
    auto fail = [&](NSString* key) {
        if (error) *error = NSLocalizedString(key, nil);
        return NO;
    };
    if (NSString* reason = [self stateBlockedReason]) {
        if (error) *error = reason;
        return NO;
    }
    if (slot < 1 || slot > 10 || !_loaded.load() || !self.titleID)
        return fail(@"state.error.notReady");
    MKStateSlotStatus status = [self stateSlotStatus:slot];
    if (status == MKStateSlotEmpty) return fail(@"state.error.empty");
    if (status == MKStateSlotInvalid) return fail(@"state.error.invalid");
    bool expected = false;
    if (!_stateOpPending.compare_exchange_strong(expected, true))
        return fail(@"state.error.busy");
    // A screenshot request pending in the old renderer dies with it on
    // load; don't let its guard block all future thumbnails.
    _screenshotPending = false;
    if (!Core::System::GetInstance().SendSignal(Core::System::Signal::Load,
                                                (u32)slot)) {
        _stateOpPending = false;
        return fail(@"state.error.busy");
    }
    [self clearRewindBuffer]; // recorded future no longer follows
    // LoadState runs synchronously inside RunLoop once async ops drain;
    // clear the guard when the core reports no pending operation (the
    // emu loop also clears it on ErrorSavestate).
    __weak MKCoreSession* weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        for (int i = 0; i < 100; ++i) {
            [NSThread sleepForTimeInterval:0.1];
            MKCoreSession* s = weakSelf;
            if (!s || s->_stop.load()) break;
            if (i >= 9) {
                std::unique_lock<std::mutex> lock(s->_coreAccessMutex,
                                                  std::try_to_lock);
                if (lock.owns_lock() &&
                    Core::System::GetInstance().GetSaveStateStatus() ==
                        Core::System::SaveStateStatus::NONE)
                    break;
            }
        }
        MKCoreSession* s = weakSelf;
        if (s) s->_stateOpPending = false;
    });
    return YES;
}

// ---------------------------------------------------------------- rewind
// Ring buffer of in-memory CST snapshots. Capture and load run on
// the emulation thread (serviceRewindOnEmuThread, called at RunLoop
// slice boundaries under _coreAccessMutex); everything else only
// touches the container under _rewindMutex.
static double RewindNow() {
    return std::chrono::duration<double>(
               std::chrono::steady_clock::now().time_since_epoch())
        .count();
}
// Hard memory bound regardless of configured length: a 3DS state is
// typically 5-40 MB compressed, so this still holds minutes of
// snapshots for most games and never grows without limit.
static const size_t kRewindMaxBytes = 256 * 1024 * 1024;

- (BOOL)rewindBlocked {
    // Save states do not work with online LLE (Settings > Online
    // footer says so), in a Room (core LoadState throws while
    // connected), or under the Artic loader. Take no snapshots then,
    // rather than recording states that cannot be loaded.
    if ([MKCoreSession onlineLLEEnabled]) return YES;
    if (_rewindArtic.load() || _bootHomeMenu.load()) return YES;
    if (self.roomState != MKRoomStateIdle) return YES;
    return NO;
}

- (BOOL)rewindSupported {
    return _loaded.load() && !self.rewindBlocked;
}

- (NSInteger)rewindSnapshotCount {
    std::lock_guard<std::mutex> lock(_rewindMutex);
    return (NSInteger)_rewindSnapshots.size();
}

- (NSTimeInterval)rewindBufferedSeconds {
    std::lock_guard<std::mutex> lock(_rewindMutex);
    if (_rewindTimes.empty()) return 0;
    double span = _rewindTimes.back() - _rewindTimes.front();
    return span + (double)MKPrefs.rewindIntervalSeconds;
}

- (BOOL)rewindAvailable {
    return MKPrefs.rewindEnabled && self.rewindSupported &&
           self.rewindSnapshotCount > 0;
}

- (void)clearRewindBuffer {
    std::lock_guard<std::mutex> lock(_rewindMutex);
    _rewindSnapshots.clear();
    _rewindTimes.clear();
    _rewindBytes = 0;
}

- (void)rewindMemoryWarning {
    std::lock_guard<std::mutex> lock(_rewindMutex);
    while (_rewindSnapshots.size() > 1 &&
           _rewindBytes > kRewindMaxBytes / 2) {
        _rewindBytes -= _rewindSnapshots.front().length;
        _rewindSnapshots.pop_front();
        _rewindTimes.pop_front();
    }
}

- (BOOL)rewindStep {
    if (!self.rewindAvailable) return NO;
    bool expected = false;
    if (!_stateOpPending.compare_exchange_strong(expected, true))
        return NO;
    _screenshotPending = false;
    _rewindLoadPending = true;
    return YES;
}

/// Emulation thread only, _coreAccessMutex held, game loaded.
- (void)serviceRewindOnEmuThread {
    if (_rewindLoadPending.exchange(false)) {
        if (self.rewindBlocked) {
            // Joined a Room / enabled online LLE since the request:
            // loading now would desync multiplayer. Drop the buffer.
            [self clearRewindBuffer];
            _stateOpPending = false;
            return;
        }
        NSData* snapshot = nil;
        {
            std::lock_guard<std::mutex> lock(_rewindMutex);
            if (!_rewindSnapshots.empty()) {
                snapshot = _rewindSnapshots.back();
                _rewindBytes -= snapshot.length;
                _rewindSnapshots.pop_back();
                _rewindTimes.pop_back();
            }
        }
        BOOL loaded = NO;
        NSString* failure = nil;
        if (snapshot) {
            try {
                std::vector<u8> buffer((const u8*)snapshot.bytes,
                                       (const u8*)snapshot.bytes +
                                           snapshot.length);
                loaded = Core::System::GetInstance().LoadStateBuffer(
                    std::move(buffer));
                if (!loaded)
                    failure = NSLocalizedString(@"state.error.failed", nil);
            } catch (const std::exception& e) {
                failure = [NSString stringWithUTF8String:e.what()];
            } catch (...) {
                failure = NSLocalizedString(@"state.error.failed", nil);
            }
        }
        _stateOpPending = false;
        // Next snapshot one interval after the rewound moment, so
        // the buffer records the new timeline from here.
        _nextRewindCapture =
            RewindNow() + (double)MKPrefs.rewindIntervalSeconds;
        if (failure) {
            __weak MKCoreSession* weakSelf = self;
            dispatch_async(dispatch_get_main_queue(), ^{
                MKCoreSession* session = weakSelf;
                if (session && session.onStateError)
                    session.onStateError(failure);
            });
        }
        return;
    }

    double now = RewindNow();
    // Fast path: most slices are not due. Config/blocked checks
    // (NSUserDefaults, room state) run at most once per interval,
    // or 1 Hz while disabled/blocked.
    if (_nextRewindCapture != 0 && now < _nextRewindCapture) return;
    double interval = (double)MKPrefs.rewindIntervalSeconds;
    if (_nextRewindCapture == 0) {
        _nextRewindCapture = now + interval;
        return;
    }
    if (!MKPrefs.rewindEnabled || _rewindCaptureFailed.load() ||
        _stateOpPending.load() || self.rewindBlocked) {
        _nextRewindCapture = now + 1.0;
        return;
    }
    _nextRewindCapture = now + interval;
    auto& system = Core::System::GetInstance();
    if (!system.GetAppLoader().SupportsSaveStates()) {
        _rewindCaptureFailed = true; // e.g. Artic; never retry
        return;
    }
    std::vector<u8> buffer;
    try {
        buffer = system.SaveStateBuffer();
    } catch (const std::exception& e) {
        // One failure (loader without states, serialization error)
        // disables capture for this session instead of hitching
        // every interval; the game itself keeps running.
        NSLog(@"Mikan rewind: snapshot failed, disabling capture: %s",
              e.what());
        _rewindCaptureFailed = true;
        return;
    } catch (...) {
        _rewindCaptureFailed = true;
        return;
    }
    if (buffer.empty()) return;
    NSData* snapshot = [NSData dataWithBytes:buffer.data()
                                      length:buffer.size()];
    double length = (double)MKPrefs.rewindLengthSeconds;
    size_t maxCount = (size_t)std::max(1.0, std::ceil(length / interval)) + 1;
    std::lock_guard<std::mutex> lock(_rewindMutex);
    _rewindSnapshots.push_back(snapshot);
    _rewindTimes.push_back(now);
    _rewindBytes += snapshot.length;
    while (_rewindSnapshots.size() > 1 &&
           (_rewindSnapshots.size() > maxCount ||
            _rewindBytes > kRewindMaxBytes ||
            now - _rewindTimes.front() > length + interval)) {
        _rewindBytes -= _rewindSnapshots.front().length;
        _rewindSnapshots.pop_front();
        _rewindTimes.pop_front();
    }
}

- (void)setSpeedMultiplier:(double)multiplier {
    if (multiplier < 0.25) multiplier = 0.25;
    if (multiplier > 8) multiplier = 8;
    Settings::values.frame_limit.SetValue(100.0 * multiplier);
    std::lock_guard<std::mutex> lock(_coreAccessMutex);
    Core::System::GetInstance().ApplySettings();
    // ApplySettings recomputes layout with portrait=false (core
    // default arg), expanding screens into the black bars; restore.
    [self resizeToPixelSize:_pixelSize portrait:_portrait];
}
- (NSArray<NSDictionary<NSString*, id>*>*)cheats {
    NSMutableArray* result = [NSMutableArray array];
    if (!_loaded.load()) return result;
    std::lock_guard<std::mutex> lock(_coreAccessMutex);
    for (const auto& cheat : Core::System::GetInstance().CheatEngine().GetCheats()) {
        [result addObject:@{
            @"name": [NSString stringWithUTF8String:cheat->GetName().c_str()],
            @"enabled": @(cheat->IsEnabled()),
        }];
    }
    return result;
}
- (void)setCheatEnabled:(BOOL)enabled atIndex:(NSInteger)index {
    if (!_loaded.load()) return;
    std::lock_guard<std::mutex> lock(_coreAccessMutex);
    auto& engine = Core::System::GetInstance().CheatEngine();
    NSInteger seen = -1;
    for (const auto& cheat : engine.GetCheats()) {
        if (++seen == index) {
            cheat->SetEnabled(enabled);
            break;
        }
    }
    if (seen < index) return;
    if (self.titleID) engine.SaveCheatFile(self.titleID);
}

// --- Equal-speed 60 FPS MOD (user-supplied code patch) ---
// The known equal-speed patch is Pokémon Ultra Sun v1.2 only
// (00040000001B5000); Ultra Moon offsets differ and no Moon version
// exists. The patch file is not bundled (no license to redistribute);
// the user imports it and the core applies load/mods/<tid>/exefs/
// code.ips|code.bps at boot (ncch_container). Toggling renames the
// file to/from *.disabled, effective next launch. Do not combine
// with old 60fps cheats (patch author's warning).
static NSURL* MKModPatchURL(uint64_t titleID, BOOL enabled) {
    PrepareUserDirectory();
    NSString* load = [NSString stringWithUTF8String:
        FileUtil::GetUserPath(FileUtil::UserPath::LoadDir).c_str()];
    NSString* dir = [load stringByAppendingPathComponent:
        [NSString stringWithFormat:@"mods/%016llX/exefs",
                                   (unsigned long long)titleID]];
    for (NSString* name in @[@"code.ips", @"code.bps"]) {
        NSString* file = enabled ? name
                                 : [name stringByAppendingString:@".disabled"];
        NSURL* url = [NSURL fileURLWithPath:
            [dir stringByAppendingPathComponent:file]];
        if ([NSFileManager.defaultManager fileExistsAtPath:url.path])
            return url;
    }
    return nil;
}
- (BOOL)hasSixtyFPSMod {
    return self.titleID == 0x00040000001B5000ULL &&
           (MKModPatchURL(self.titleID, YES) ||
            MKModPatchURL(self.titleID, NO));
}
- (BOOL)sixtyFPSModEnabled {
    return self.titleID == 0x00040000001B5000ULL &&
           MKModPatchURL(self.titleID, YES) != nil;
}
+ (BOOL)hasCodePatchForTitleID:(uint64_t)titleID enabled:(BOOL)enabled {
    return titleID && MKModPatchURL(titleID, enabled) != nil;
}
+ (BOOL)setCodePatchEnabled:(BOOL)enabled
                 forTitleID:(uint64_t)titleID
                      error:(NSString**)error {
    if (error) *error = nil;
    NSURL* src = titleID ? MKModPatchURL(titleID, !enabled) : nil;
    if (!src) {
        // Already in the requested state counts as success; no patch
        // at all is a failure the caller should surface.
        if (titleID && MKModPatchURL(titleID, enabled)) return YES;
        if (error) *error = NSLocalizedString(@"mod.noCodePatch", nil);
        return NO;
    }
    NSString* name = src.lastPathComponent;
    NSString* destName = enabled
        ? [name stringByDeletingPathExtension] // code.ips.disabled -> code.ips
        : [name stringByAppendingString:@".disabled"];
    // stringByDeletingPathExtension on code.ips.disabled gives code.ips.
    NSURL* dest = [src.URLByDeletingLastPathComponent
        URLByAppendingPathComponent:destName];
    NSFileManager* fm = NSFileManager.defaultManager;
    // A stale twin at the destination (shadow file from an older
    // import) would make the rename fail and leave the toggle stuck;
    // the file being renamed is the one the user just chose.
    if ([fm fileExistsAtPath:dest.path] &&
        ![fm removeItemAtURL:dest error:nil]) {
        if (error) *error = dest.lastPathComponent;
        return NO;
    }
    NSError* moveError = nil;
    if (![fm moveItemAtURL:src toURL:dest error:&moveError]) {
        if (error) *error = moveError.localizedDescription;
        return NO;
    }
    return YES;
}
- (BOOL)setSixtyFPSModEnabled:(BOOL)enabled error:(NSString**)error {
    if (self.titleID != 0x00040000001B5000ULL) {
        if (error) *error = NSLocalizedString(@"mod.noCodePatch", nil);
        return NO;
    }
    return [MKCoreSession setCodePatchEnabled:enabled
                                   forTitleID:self.titleID
                                        error:error];
}
+ (BOOL)needsUltraSunUpdateWarningForTitleID:(uint64_t)titleID {
    if (titleID != 0x00040000001B5000ULL) return NO;
    // installedContentInfoForTitleID reports the raw TMD version;
    // nothing in the app decodes it into "v1.2", so only the
    // no-update case (patch definitely targets different code) warns.
    return [self installedContentInfoForTitleID:titleID][@"updateVersion"] == nil;
}
+ (BOOL)installModPatchAtURL:(NSURL*)url forTitleID:(uint64_t)titleID {
    if (!titleID) return NO;
    NSData* data = nil;
    NSString* name = nil;
    NSString* ext = url.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"ips"] || [ext isEqualToString:@"bps"]) {
        data = [NSData dataWithContentsOfURL:url];
        name = [@"code." stringByAppendingString:ext];
    } else if ([ext isEqualToString:@"zip"]) {
        data = [MKSaveArchive modPatchDataFromZipAtURL:url fileName:&name];
    }
    if (!data.length || !name) return NO;
    // Validate magic so a wrong file is rejected instead of breaking boot.
    if ([name hasSuffix:@".ips"]) {
        if (data.length < 8 ||
            memcmp(data.bytes, "PATCH", 5) != 0) return NO;
    } else if (data.length < 4 || memcmp(data.bytes, "BPS1", 4) != 0) {
        return NO;
    }
    PrepareUserDirectory();
    NSString* load = [NSString stringWithUTF8String:
        FileUtil::GetUserPath(FileUtil::UserPath::LoadDir).c_str()];
    NSString* dir = [load stringByAppendingPathComponent:
        [NSString stringWithFormat:@"mods/%016llX/exefs",
                                   (unsigned long long)titleID]];
    NSFileManager* fm = NSFileManager.defaultManager;
    if (![fm createDirectoryAtPath:dir withIntermediateDirectories:YES
                        attributes:nil error:nil]) return NO;
    // Remove any previous patch (either format/state) first.
    for (NSString* old in @[@"code.ips", @"code.bps",
                            @"code.ips.disabled", @"code.bps.disabled"])
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:old]
                       error:nil];
    return [data writeToFile:[dir stringByAppendingPathComponent:name]
                  atomically:YES];
}


+ (NSDictionary<NSString*, id>*)modImportPlanAtURL:(NSURL*)url
                                        forTitleID:(uint64_t)titleID {
    if (!titleID) return nil;
    NSString* tid = [NSString stringWithFormat:@"%016llX",
                                               (unsigned long long)titleID];
    NSDictionary<NSString*, NSData*>* files = nil;
    NSArray<NSString*>* skipped = @[];
    NSString* ext = url.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"ips"] || [ext isEqualToString:@"bps"]) {
        NSData* data = [NSData dataWithContentsOfURL:url];
        if (!data.length) return nil;
        files = @{[NSString stringWithFormat:
                      @"load/mods/%@/exefs/code.%@", tid, ext]: data};
    } else if ([ext isEqualToString:@"zip"]) {
        files = [MKSaveArchive modFilesFromZipAtURL:url
                                         forTitleID:tid
                                     skippedEntries:&skipped];
    }
    if (!files.count) return nil;
    // Validate code patch magic so a wrong file cannot break boot.
    for (NSString* dest in files) {
        NSData* data = files[dest];
        NSString* name = dest.lastPathComponent;
        if (([name isEqualToString:@"code.ips"] ||
             [name isEqualToString:@"code.ips.disabled"]) &&
            (data.length < 8 || memcmp(data.bytes, "PATCH", 5) != 0))
            return nil;
        if (([name isEqualToString:@"code.bps"] ||
             [name isEqualToString:@"code.bps.disabled"]) &&
            (data.length < 4 || memcmp(data.bytes, "BPS1", 4) != 0))
            return nil;
    }
    PrepareUserDirectory();
    NSString* coreDir = MKLibrary.sharedLibrary.coreUserDirectory.path;
    NSMutableArray<NSString*>* conflicts = [NSMutableArray array];
    for (NSString* dest in files) {
        if ([NSFileManager.defaultManager
                fileExistsAtPath:[coreDir stringByAppendingPathComponent:dest]])
            [conflicts addObject:dest];
    }
    return @{@"files": files, @"conflicts": conflicts,
             @"skipped": skipped ?: @[]};
}
+ (BOOL)installModFiles:(NSDictionary<NSString*, NSData*>*)files {
    if (!files.count) return NO;
    PrepareUserDirectory();
    NSString* coreDir = MKLibrary.sharedLibrary.coreUserDirectory.path;
    NSFileManager* fm = NSFileManager.defaultManager;
    for (NSString* dest in files) {
        // Destinations are generated by modFilesFromZipAtURL, but never
        // trust a path blindly: no absolute, no parent traversal.
        if ([dest hasPrefix:@"/"] ||
            [[dest componentsSeparatedByString:@"/"] containsObject:@".."])
            return NO;
    }
    // Code patch variants (ips/bps x enabled/disabled) in exefs/ or
    // the mods root shadow each other: the core applies the first it
    // finds, and a stale twin blocks the enable/disable rename. Keep
    // exactly one winner per title (core priority order) and delete
    // every other variant, whether it came from this import or an
    // older one. Textures and other files are never cleaned up.
    static NSArray<NSString*>* kVariants;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        kVariants = @[@"code.ips", @"code.bps", @"code.ips.disabled",
                      @"code.bps.disabled"];
    });
    // A patch destination is load/mods/<tid>/code.* or
    // load/mods/<tid>/exefs/code.* -- not e.g. romfs/code.ips, which
    // is layered game data and must be left alone.
    BOOL (^isPatchDest)(NSString*) = ^BOOL(NSString* dest) {
        if (![kVariants containsObject:dest.lastPathComponent]) return NO;
        NSArray<NSString*>* parts = [dest componentsSeparatedByString:@"/"];
        if (![parts.firstObject isEqualToString:@"load"] ||
            parts.count < 4 || ![parts[1] isEqualToString:@"mods"])
            return NO;
        return parts.count == 4 ||
               (parts.count == 5 && [parts[3] isEqualToString:@"exefs"]);
    };
    NSMutableDictionary<NSString*, NSString*>* winnerByModsRoot =
        [NSMutableDictionary dictionary];
    for (NSString* dest in files) {
        NSString* name = dest.lastPathComponent;
        NSUInteger variant = [kVariants indexOfObject:name];
        if (variant == NSNotFound || !isPatchDest(dest)) continue;
        NSString* parent = dest.stringByDeletingLastPathComponent;
        NSString* modsRoot = [parent.lastPathComponent isEqualToString:@"exefs"]
            ? parent.stringByDeletingLastPathComponent : parent;
        if (![modsRoot hasPrefix:@"load/mods/"]) continue;
        // Lower is better: exefs before mods root, then variant order.
        NSInteger rank = ([parent.lastPathComponent isEqualToString:@"exefs"]
                              ? 0 : 4) + (NSInteger)variant;
        NSString* current = winnerByModsRoot[modsRoot];
        if (!current) {
            winnerByModsRoot[modsRoot] = dest;
            continue;
        }
        NSString* currentParent = current.stringByDeletingLastPathComponent;
        NSInteger currentRank =
            ([currentParent.lastPathComponent isEqualToString:@"exefs"]
                 ? 0 : 4) +
            (NSInteger)[kVariants indexOfObject:current.lastPathComponent];
        if (rank < currentRank) winnerByModsRoot[modsRoot] = dest;
    }
    NSSet<NSString*>* winners =
        [NSSet setWithArray:winnerByModsRoot.allValues];
    for (NSString* dest in files) {
        if (isPatchDest(dest) && [dest hasPrefix:@"load/mods/"] &&
            ![winners containsObject:dest])
            continue; // shadow variant from the same import
        NSString* path = [coreDir stringByAppendingPathComponent:dest];
        if (![fm createDirectoryAtPath:path.stringByDeletingLastPathComponent
           withIntermediateDirectories:YES attributes:nil error:nil])
            return NO;
        if (![files[dest] writeToFile:path atomically:YES]) return NO;
    }
    // The winner is safely written; now remove the other variants.
    for (NSString* modsRoot in winnerByModsRoot) {
        NSString* winner = winnerByModsRoot[modsRoot];
        for (NSString* dir in @[modsRoot,
                                [modsRoot stringByAppendingPathComponent:@"exefs"]]) {
            for (NSString* variant in kVariants) {
                NSString* candidate =
                    [dir stringByAppendingPathComponent:variant];
                if ([candidate isEqualToString:winner]) continue;
                [fm removeItemAtPath:
                        [coreDir stringByAppendingPathComponent:candidate]
                               error:nil];
            }
        }
    }
    return YES;
}

- (void)setSwapScreen:(BOOL)swap {
    Settings::values.swap_screen.SetValue(swap);
    [self resizeToPixelSize:_pixelSize portrait:_portrait];
}
+ (NSDictionary<NSString*, id>*)installedContentInfoForTitleID:(uint64_t)titleID {
    NSMutableDictionary* info = [NSMutableDictionary dictionary];
    if (!titleID) return info;
    PrepareUserDirectory();
    const u64 lo = titleID & 0xFFFFFFFF;
    auto readVersion = [&](u64 tid) -> NSNumber* {
        std::string path = Service::AM::GetTitleMetadataPath(
            Service::FS::MediaType::SDMC, tid);
        FileSys::TitleMetadata tmd;
        if (tmd.Load(path) != Loader::ResultStatus::Success) return nil;
        return @(tmd.GetTitleVersion());
    };
    if (NSNumber* v = readVersion(0x0004000E00000000ULL | lo))
        info[@"updateVersion"] = v;
    if (NSNumber* v = readVersion(0x0004008C00000000ULL | lo)) {
        info[@"dlcVersion"] = v;
        // Count DLC content files actually installed.
        NSString* dir = [NSString stringWithFormat:
            @"%@/sdmc/Nintendo 3DS/00000000000000000000000000000000/"
             "00000000000000000000000000000000/title/0004008c/%08llx/content",
            MKLibrary.sharedLibrary.coreUserDirectory.path,
            (unsigned long long)lo];
        NSUInteger count = 0;
        for (NSString* f in [NSFileManager.defaultManager
                 contentsOfDirectoryAtPath:dir error:nil]) {
            if ([f.pathExtension isEqualToString:@"app"]) ++count;
        }
        info[@"dlcCount"] = @(count);
    }
    return info;
}

- (void)captureScreenshotWithCompletion:(void (^)(UIImage*))completion {
    bool expected = false;
    if (!_loaded.load() || !_window ||
        !_screenshotPending.compare_exchange_strong(expected, true)) {
        completion(nil);
        return;
    }
    auto layout = _window->GetFramebufferLayout();
    const std::size_t w = layout.width, h = layout.height;
    if (!w || !h) {
        _screenshotPending = false;
        completion(nil);
        return;
    }
    // The core writes into this buffer from the renderer when the next
    // frame is presented, then calls back with invert_y (NOT success:
    // Vulkan passes false, OpenGL true). If no frame comes (paused),
    // abandon after a timeout but keep the buffer alive until the core
    // eventually calls back, so it never writes into freed memory.
    struct Capture {
        std::atomic<bool> finished{false};
        uint8_t* pixels = nullptr;
    };
    auto capture = std::make_shared<Capture>();
    capture->pixels = new uint8_t[w * h * 4]();
    __weak MKCoreSession* weakSelf = self;
    // Timeout delivers nil but does not clear _screenshotPending: the
    // core still holds the request, and a second RequestScreenshot
    // would be silently ignored (callback never called). Only the
    // core callback clears the guard.
    auto finish = [completion, capture, weakSelf](UIImage* image, bool fromCore) {
        if (fromCore) {
            MKCoreSession* session = weakSelf;
            if (session) session->_screenshotPending = false;
        }
        bool expected = false;
        if (!capture->finished.compare_exchange_strong(expected, true))
            return;
        dispatch_async(dispatch_get_main_queue(), ^{ completion(image); });
    };
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{ finish(nil, false); });
    std::lock_guard<std::mutex> lock(_coreAccessMutex);
    if (!_loaded.load()) {
        _screenshotPending = false;
        finish(nil, false);
        return;
    }
    Core::System::GetInstance().GPU().Renderer().RequestScreenshot(
        capture->pixels,
        [capture, finish, w, h](bool invertY) {
            UIImage* image = nil;
            // Core delivers BGRA bytes (QImage::Format_RGB32 layout).
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGContextRef ctx = CGBitmapContextCreate(
                capture->pixels, w, h, 8, w * 4, space,
                kCGImageAlphaPremultipliedFirst |
                    kCGBitmapByteOrder32Little);
            if (ctx) {
                CGImageRef cg = CGBitmapContextCreateImage(ctx);
                if (cg) {
                    image = [UIImage imageWithCGImage:cg];
                    CGImageRelease(cg);
                }
                CGContextRelease(ctx);
            }
            CGColorSpaceRelease(space);
            if (image && invertY) {
                UIGraphicsImageRenderer* renderer =
                    [[UIGraphicsImageRenderer alloc] initWithSize:image.size];
                image = [renderer
                    imageWithActions:^(UIGraphicsImageRendererContext* c) {
                        CGContextTranslateCTM(c.CGContext, 0, image.size.height);
                        CGContextScaleCTM(c.CGContext, 1, -1);
                        [image drawInRect:CGRectMake(0, 0, image.size.width,
                                                     image.size.height)];
                    }];
            }
            delete[] capture->pixels;
            capture->pixels = nullptr;
            finish(image, true);
        },
        layout);
}

- (void)setSingleScreen:(BOOL)single {
    Settings::values.layout_option.SetValue(
        single ? Settings::LayoutOption::SingleScreen : Settings::LayoutOption::CustomLayout);
    [self resizeToPixelSize:_pixelSize portrait:_portrait];
}

+ (uint64_t)titleIDForGameURL:(NSURL*)url {
    RegisterFactoriesOnce();
    PrepareUserDirectory();
    auto loader = Loader::GetLoader(url.path.UTF8String);
    if (!loader) return 0;
    u64 pid = 0;
    return loader->ReadProgramId(pid) == Loader::ResultStatus::Success ? pid : 0;
}
+ (NSString*)titleForGameURL:(NSURL*)url {
    RegisterFactoriesOnce();
    PrepareUserDirectory();
    auto loader = Loader::GetLoader(url.path.UTF8String);
    if (!loader) return nil;
    std::string title;
    if (loader->ReadTitle(title, false) != Loader::ResultStatus::Success || title.empty())
        return nil;
    return [NSString stringWithUTF8String:title.c_str()];
}


+ (void)reloadAESKeys {
    // After a keys import (or manual placement) the in-core key set must
    // be reloaded: InitKeys is otherwise once-per-process, so keys added
    // after any earlier core touch would stay invisible until restart.
    // PrepareUserDirectory copies the imported file into sysdata (and
    // normalizes a manual sysdata file) before the reload reads it.
    PrepareUserDirectory();
    HW::AES::InitKeys(true);
}

+ (void)installCIAAtURL:(NSURL*)url
               progress:(void (^)(double))progress
             completion:(void (^)(BOOL, NSString*))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        RegisterFactoriesOnce();
        PrepareUserDirectory();
        // Encrypted CIA installs decrypt with the user's keys; make sure
        // the core has the current sysdata/keys.txt loaded even if keys
        // were imported/placed after an earlier core touch in this
        // process (InitKeys is once-per-process without force).
        HW::AES::InitKeys(true);
        ApplyMaxPerformanceSettings();
        // Identify the title up front (plain/zcia; a bcia bundle simply
        // gets the generic success message) so success can name the
        // installed update/DLC version instead of saying nothing.
        uint64_t ciaTitleID = 0;
        uint16_t ciaVersion = 0;
        {
            auto inFile = std::make_unique<FileUtil::IOFile>(url.path.UTF8String, "rb");
            std::unique_ptr<FileUtil::IOFileBase> file = std::move(inFile);
            if (FileUtil::Z3DSReadIOFile::GetUnderlyingFileMagic(file.get()) != std::nullopt) {
                file = std::make_unique<FileUtil::Z3DSReadIOFile>(std::move(file));
            }
            FileSys::CIAContainer container;
            if (container.Load(file.get()) == Loader::ResultStatus::Success) {
                ciaTitleID = container.GetTitleMetadata().GetTitleID();
                ciaVersion = container.GetTitleMetadata().GetTitleVersion();
            }
        }
        std::function<Service::AM::ProgressCallback> callback =
            [progress](std::size_t written, std::size_t total) {
                if (progress && total > 0) {
                    double fraction = static_cast<double>(written) / total;
                    dispatch_async(dispatch_get_main_queue(), ^{ progress(fraction); });
                }
            };
        Service::AM::InstallStatus status =
            Service::AM::InstallCIA(url.path.UTF8String, std::move(callback));
        BOOL ok = status == Service::AM::InstallStatus::Success;
        NSString* message = nil;
        if (ok) {
            const uint64_t high = ciaTitleID >> 32;
            if (high == 0x0004000E) {
                message = [NSString stringWithFormat:
                    NSLocalizedString(@"import.cia.updateInstalled", nil),
                    @(ciaVersion)];
            } else if (high == 0x0004008C) {
                message = [NSString stringWithFormat:
                    NSLocalizedString(@"import.cia.dlcInstalled", nil),
                    @(ciaVersion)];
            } else {
                message = NSLocalizedString(@"import.cia.installed", nil);
            }
        } else {
            // Name the entries the effective keys file is missing (names
            // only, never key material) when that explains the failure:
            // no title-key entries at all, no NCCH slot keys, or no RSA
            // entries for the signature checks decryption turns on.
            const unsigned missing = MKLibrary.sharedLibrary.missingInstallKeyMask;
            auto missingNames = [](unsigned mask) {
                return [[MKLibrary namesForMissingKeyMask:mask]
                    componentsJoinedByString:@", "];
            };
            switch (status) {
            case Service::AM::InstallStatus::ErrorMissingKeys: {
                unsigned mask = missing & MKKeysMissingTitleKeyMask;
                // Universal entries present: the ticket needs a specific
                // common<index> this file does not contain.
                NSString* names = mask ? missingNames(mask) : @"common0-common5";
                message = [NSString stringWithFormat:
                    NSLocalizedString(@"error.cia.missingKeys", nil), names];
                break;
            }
            case Service::AM::InstallStatus::ErrorDecryptionFailed: {
                message = NSLocalizedString(@"error.cia.decryptFailed", nil);
                unsigned mask = missing & MKKeysMissingNCCHMask;
                if (mask) {
                    message = [message stringByAppendingFormat:@"\n%@",
                        [NSString stringWithFormat:
                            NSLocalizedString(@"error.cia.missingEntries", nil),
                            missingNames(mask)]];
                }
                break;
            }
            case Service::AM::InstallStatus::ErrorSignatureVerificationFailed: {
                unsigned mask =
                    missing & (MKKeysMissingTitleKeyMask | MKKeysMissingRSAMask);
                if (mask) {
                    // e.g. generatorConstant absent (title key derived
                    // wrongly, content hash then mismatches) or the RSA
                    // entries signature verification needs are absent.
                    message = [NSString stringWithFormat:
                        NSLocalizedString(@"error.cia.missingKeys", nil),
                        missingNames(mask)];
                } else {
                    message =
                        NSLocalizedString(@"error.cia.verificationFailed", nil);
                }
                break;
            }
            case Service::AM::InstallStatus::ErrorEncrypted:
                message = NSLocalizedString(@"error.cia.encrypted", nil);
                break;
            case Service::AM::InstallStatus::ErrorInvalid:
                message = NSLocalizedString(@"error.cia.invalid", nil);
                break;
            default:
                message = NSLocalizedString(@"error.cia.installFailed", nil);
                break;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ completion(ok, message); });
    });
}


+ (UIImage*)iconForGameURL:(NSURL*)url {
    RegisterFactoriesOnce();
    PrepareUserDirectory();
    auto loader = Loader::GetLoader(url.path.UTF8String);
    if (!loader) return nil;
    std::vector<u8> buffer;
    if (loader->ReadIcon(buffer, true) != Loader::ResultStatus::Success ||
        !Loader::IsValidSMDH(buffer))
        return nil;
    Loader::SMDH smdh;
    std::memcpy(&smdh, buffer.data(), sizeof(smdh));
    std::vector<u16> rgb565 = smdh.GetIcon(true);
    const int size = 48;
    std::vector<u32> rgba(size * size);
    for (int i = 0; i < size * size; ++i) {
        u16 px = rgb565[i];
        u32 r = ((px >> 11) & 0x1F) * 255 / 31;
        u32 g = ((px >> 5) & 0x3F) * 255 / 63;
        u32 b = (px & 0x1F) * 255 / 31;
        rgba[i] = (0xFFu << 24) | (b << 16) | (g << 8) | r;
    }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(rgba.data(), size, size, 8, size * 4, space,
                                             kCGImageAlphaPremultipliedLast |
                                                 kCGBitmapByteOrder32Little);
    CGImageRef image = ctx ? CGBitmapContextCreateImage(ctx) : nullptr;
    if (ctx) CGContextRelease(ctx);
    CGColorSpaceRelease(space);
    if (!image) return nil;
    UIImage* result = [UIImage imageWithCGImage:image];
    CGImageRelease(image);
    return result;
}
+ (NSString*)publisherForGameURL:(NSURL*)url {
    RegisterFactoriesOnce();
    PrepareUserDirectory();
    auto loader = Loader::GetLoader(url.path.UTF8String);
    if (!loader) return nil;
    std::vector<u8> buffer;
    if (loader->ReadIcon(buffer, true) != Loader::ResultStatus::Success ||
        !Loader::IsValidSMDH(buffer))
        return nil;
    Loader::SMDH smdh;
    std::memcpy(&smdh, buffer.data(), sizeof(smdh));
    // Japanese first, then English.
    for (auto lang : {Loader::SMDH::TitleLanguage::Japanese,
                      Loader::SMDH::TitleLanguage::English}) {
        auto& entry = smdh.titles[static_cast<int>(lang)];
        std::u16string publisher(reinterpret_cast<const char16_t*>(entry.publisher.data()));
        while (!publisher.empty() && publisher.back() == 0) publisher.pop_back();
        if (!publisher.empty())
            return [[NSString alloc] initWithBytes:publisher.data()
                                            length:publisher.size() * 2
                                          encoding:NSUTF16LittleEndianStringEncoding];
    }
    return nil;
}


// --- Local-wireless multiplayer (Azahar Room) + online system files ---

- (NSDictionary<NSString*, id>*)perfStats {
    NSString* topService;
    {
        std::lock_guard<std::mutex> lock(_perfStatsMutex);
        topService = _perfTopIpcService ?: @"";
    }
    return @{@"speed": @(_perfSpeed.load()), @"gameFps": @(_perfGameFps.load()),
             @"frametimeMs": @(_perfFrametimeMs.load()), @"gpuMs": @(_perfGpuMs.load()),
             @"swapMs": @(_perfSwapMs.load()), @"factor": @(_perfFactor.load()),
             @"svcMs": @(_perfSvcMs.load()), @"ipcMs": @(_perfIpcMs.load()),
             @"cpuMs": @(_perfCpuMs.load()), @"systemFps": @(_perfSystemFps.load()),
             @"ipcShare": @(_perfIpcShare.load()), @"topIpcMs": @(_perfTopIpcMs.load()),
             @"topIpcCount": @(_perfTopIpcCount.load()), @"topIpcService": topService};
}
static NSString* RoomConsoleId();

+ (BOOL)isValidRoomUsername:(NSString*)name {
    NSString* trimmed = [name stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length < 4 || trimmed.length > 20) return NO;
    static NSCharacterSet* allowed;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        allowed = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._- "];
    });
    return [trimmed rangeOfCharacterFromSet:allowed.invertedSet].location ==
           NSNotFound;
}

+ (NSString*)roomUsername {
    NSString* name = [NSUserDefaults.standardUserDefaults stringForKey:@"MKRoomUsername"];
    if ([MKCoreSession isValidRoomUsername:name])
        return [name stringByTrimmingCharactersInSet:
            NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // Unique-per-install default: two Mikan users in one Room must
    // not collide on the plain "Mikan" name. The suffix comes from
    // the stable Room console ID, so it is the same every launch.
    NSString* suffix = [RoomConsoleId() substringToIndex:6].uppercaseString;
    return [@"Mikan" stringByAppendingString:suffix];
}

+ (BOOL)setRoomUsername:(NSString*)name {
    NSString* trimmed = [name stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (![MKCoreSession isValidRoomUsername:trimmed]) return NO;
    [NSUserDefaults.standardUserDefaults setObject:trimmed
                                            forKey:@"MKRoomUsername"];
    return YES;
}

+ (NSString*)localIPAddress {
    struct ifaddrs* interfaces = nullptr;
    if (getifaddrs(&interfaces) != 0) return nil;
    NSString* result = nil;
    for (struct ifaddrs* ifa = interfaces; ifa; ifa = ifa->ifa_next) {
        if (!ifa->ifa_addr || ifa->ifa_addr->sa_family != AF_INET) continue;
        if (!(ifa->ifa_flags & IFF_UP) || (ifa->ifa_flags & IFF_LOOPBACK)) continue;
        if (strncmp(ifa->ifa_name, "pdp_ip", 6) == 0) continue; // cellular
        char buffer[INET_ADDRSTRLEN];
        auto* addr = reinterpret_cast<struct sockaddr_in*>(ifa->ifa_addr);
        if ((ntohl(addr->sin_addr.s_addr) >> 16) == 0xA9FE) continue; // link-local
        if (inet_ntop(AF_INET, &addr->sin_addr, buffer, sizeof(buffer))) {
            result = [NSString stringWithUTF8String:buffer];
            if (strcmp(ifa->ifa_name, "en0") == 0) break; // Wi-Fi
        }
    }
    freeifaddrs(interfaces);
    return result;
}

- (MKRoomState)roomState {
    auto room = Network::GetRoom().lock();
    if (room && room->GetState() == Network::Room::State::Open)
        return MKRoomStateHosting;
    auto member = Network::GetRoomMember().lock();
    if (!member) return MKRoomStateIdle;
    switch (member->GetState()) {
    case Network::RoomMember::State::Joining: return MKRoomStateJoining;
    case Network::RoomMember::State::Joined:
    case Network::RoomMember::State::Moderator: return MKRoomStateJoined;
    default: return MKRoomStateIdle;
    }
}

- (NSInteger)roomMemberCount {
    auto member = Network::GetRoomMember().lock();
    return member ? (NSInteger)member->GetMemberInformation().size() : 0;
}

- (NSArray<NSString*>*)roomParticipantNames {
    auto member = Network::GetRoomMember().lock();
    if (!member) return @[];
    NSMutableArray<NSString*>* names = [NSMutableArray array];
    for (const auto& info : member->GetMemberInformation()) {
        NSString* name = [NSString stringWithUTF8String:info.nickname.c_str()];
        if (name.length) [names addObject:name];
    }
    return names;
}


// Stable per-install identity for Room. Do NOT use Service::CFG here:
// its module only exists while a game is loaded, and room creation from
// Settings (no game running) dereferenced null and crashed.
static NSString* RoomConsoleId() {
    NSUserDefaults* defaults = NSUserDefaults.standardUserDefaults;
    NSString* uuid = [defaults stringForKey:@"MKRoomConsoleId"];
    if (!uuid.length) {
        uuid = [NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-"
                                                                 withString:@""]
                   .lowercaseString;
        [defaults setObject:uuid forKey:@"MKRoomConsoleId"];
    }
    return uuid;
}
static std::array<u8, 6> RoomMacAddress() {
    NSString* uuid = RoomConsoleId();
    std::array<u8, 6> mac{};
    for (int i = 0; i < 6; ++i) {
        unsigned int byte = 0;
        [[NSScanner scannerWithString:[uuid substringWithRange:NSMakeRange(i * 2, 2)]]
            scanHexInt:&byte];
        mac[i] = (u8)byte;
    }
    mac[0] = (mac[0] & 0xFC) | 0x02; // locally administered, unicast
    return mac;
}

- (BOOL)hostRoomWithName:(NSString*)name
                password:(NSString*)password
                    port:(uint16_t)port
              maxPlayers:(NSInteger)maxPlayers
                   error:(NSString**)error {
    PrepareUserDirectory();
    EnsureNetworkInit();
    auto room = Network::GetRoom().lock();
    auto member = Network::GetRoomMember().lock();
    if (!room || !member) {
        if (error) *error = NSLocalizedString(@"room.error.unavailable", nil);
        return NO;
    }
    [self leaveRoom];
    std::string username = [MKCoreSession roomUsername].UTF8String;
    bool created = false;
    try {
        // NullBackend is required: core dereferences verify_backend on
        // every join (host joining its own room included).
        if (maxPlayers < 2) maxPlayers = 2;
        if (maxPlayers > 16) maxPlayers = 16;
        created = room->Create(name.length ? name.UTF8String : "Mikan", "", "",
                               port ? port : Network::DefaultRoomPort,
                               password.length ? password.UTF8String : "",
                               (u32)maxPlayers, username, "", 0,
                               std::make_unique<Network::VerifyUser::NullBackend>());
    } catch (const std::exception& e) {
        if (error) *error = [NSString stringWithUTF8String:e.what()];
        return NO;
    }
    if (!created) {
        if (error) *error = NSLocalizedString(@"room.error.hostFailed", nil);
        return NO;
    }
    member->Join(username, RoomConsoleId().UTF8String, "127.0.0.1",
                 port ? port : Network::DefaultRoomPort, 0, RoomMacAddress(),
                 password.length ? password.UTF8String : "");
    return YES;
}

- (BOOL)joinRoomAtAddress:(NSString*)address
                 password:(NSString*)password
                     port:(uint16_t)port
                    error:(NSString**)error {
    address = [address stringByTrimmingCharactersInSet:
                   NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // Accept "host:port" as typed; ENet wants host and port separately.
    // A scheme pasted along with the address is stripped first so the
    // colon in "http://" is not mistaken for a port separator.
    NSRange scheme = [address rangeOfString:@"://"];
    if (scheme.location != NSNotFound)
        address = [address substringFromIndex:scheme.location + 3];
    NSRange colon = [address rangeOfString:@":" options:NSBackwardsSearch];
    if (colon.location != NSNotFound &&
        [address rangeOfString:@":"].location == colon.location) {
        NSString* portText = [address substringFromIndex:colon.location + 1];
        NSInteger parsed = portText.integerValue;
        if (parsed > 0 && parsed <= 65535 &&
            [portText stringByTrimmingCharactersInSet:
                NSCharacterSet.decimalDigitCharacterSet].length == 0) {
            port = (uint16_t)parsed;
            address = [address substringToIndex:colon.location];
        }
    }
    address = [MKCoreSession normalizedHostAddress:address];
    if (!address.length) {
        if (error) *error = NSLocalizedString(@"room.error.noAddress", nil);
        return NO;
    }
    PrepareUserDirectory();
    EnsureNetworkInit();
    auto member = Network::GetRoomMember().lock();
    if (!member) {
        if (error) *error = NSLocalizedString(@"room.error.unavailable", nil);
        return NO;
    }
    [self leaveRoom];
    try {
        member->Join([MKCoreSession roomUsername].UTF8String,
                     RoomConsoleId().UTF8String, address.UTF8String,
                     port ? port : Network::DefaultRoomPort, 0, RoomMacAddress(),
                     password.length ? password.UTF8String : "");
    } catch (const std::exception& e) {
        if (error) *error = [NSString stringWithUTF8String:e.what()];
        return NO;
    }
    return YES;
}

- (void)leaveRoom {
    // Core Leave()/Destroy() join their thread unconditionally; calling them
    // when idle (never joined/hosted) crashes. Guard on state.
    if (auto member = Network::GetRoomMember().lock()) {
        auto state = member->GetState();
        if (state != Network::RoomMember::State::Idle &&
            state != Network::RoomMember::State::Uninitialized)
            member->Leave();
    }
    if (auto room = Network::GetRoom().lock()) {
        if (room->GetState() == Network::Room::State::Open) room->Destroy();
    }
}

+ (NSString*)normalizedHostAddress:(NSString*)raw {
    NSString* address = [raw stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!address.length) return nil;
    // Strip a pasted scheme ("http://", "articinio://", ...).
    NSRange scheme = [address rangeOfString:@"://"];
    if (scheme.location != NSNotFound)
        address = [address substringFromIndex:scheme.location + 3];
    // Strip path / query / fragment.
    NSRange cut = [address rangeOfCharacterFromSet:
        [NSCharacterSet characterSetWithCharactersInString:@"/?#"]];
    if (cut.location != NSNotFound)
        address = [address substringToIndex:cut.location];
    // Strip a trailing :port (digits only). Any other colon means the
    // input is not a plain IPv4/hostname (e.g. an IPv6 literal, which
    // the Artic loader and Room do not accept here).
    NSRange colon = [address rangeOfString:@":" options:NSBackwardsSearch];
    if (colon.location != NSNotFound) {
        NSString* portText = [address substringFromIndex:colon.location + 1];
        if (!portText.length ||
            [portText stringByTrimmingCharactersInSet:
                NSCharacterSet.decimalDigitCharacterSet].length != 0 ||
            [address rangeOfString:@":"].location != colon.location)
            return nil;
        NSInteger parsed = portText.integerValue;
        if (parsed <= 0 || parsed > 65535) return nil;
        address = [address substringToIndex:colon.location];
    }
    address = [address stringByTrimmingCharactersInSet:
        NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!address.length || address.length > 253) return nil;
    if ([address hasSuffix:@"."])
        address = [address substringToIndex:address.length - 1];
    // IPv4: four decimal octets. A digits-and-dots string that is not
    // a valid IPv4 address is rejected rather than treated as a name.
    static NSCharacterSet* digitsDots;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        digitsDots = [NSCharacterSet
            characterSetWithCharactersInString:@"0123456789."];
    });
    if ([address rangeOfCharacterFromSet:digitsDots.invertedSet].location ==
        NSNotFound) {
        NSArray<NSString*>* octets = [address componentsSeparatedByString:@"."];
        if (octets.count != 4) return nil;
        for (NSString* octet in octets) {
            if (!octet.length || octet.length > 3) return nil;
            if (octet.integerValue > 255) return nil;
            // Reject leading zeros ("010") — ambiguous, never shown by
            // the Artic Setup Tool.
            if (octet.length > 1 && [octet hasPrefix:@"0"]) return nil;
        }
        return address;
    }
    // Hostname: dot-separated labels of letters/digits/hyphens, each
    // 1-63 chars, not starting or ending with a hyphen. A single
    // label (e.g. a Bonjour name) is allowed.
    static NSCharacterSet* labelChars;
    static dispatch_once_t labelOnce;
    dispatch_once(&labelOnce, ^{
        labelChars = [NSCharacterSet characterSetWithCharactersInString:
            @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-"];
    });
    for (NSString* label in [address componentsSeparatedByString:@"."]) {
        if (!label.length || label.length > 63) return nil;
        if ([label hasPrefix:@"-"] || [label hasSuffix:@"-"]) return nil;
        if ([label rangeOfCharacterFromSet:labelChars.invertedSet].location !=
            NSNotFound)
            return nil;
    }
    return address;
}

// Cached system-title / HOME Menu lookups: AreSystemTitlesInstalled
// and GetHomeMenuNcchPath scan the NAND tree, and Settings asks from
// cell rendering. The cache is dropped after Artic/HOME Menu sessions
// and system-file resets (invalidateSystemTitlesCache).
static NSArray<NSNumber*>* g_systemTitlesCache;
static NSMutableDictionary<NSNumber*, NSString*>* g_homeMenuPathCache;
static NSLock* SystemTitlesCacheLock() {
    static NSLock* lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSLock new]; });
    return lock;
}

+ (void)invalidateSystemTitlesCache {
    [SystemTitlesCacheLock() lock];
    g_systemTitlesCache = nil;
    g_homeMenuPathCache = nil;
    [SystemTitlesCacheLock() unlock];
}

+ (NSString*)homeMenuPathForRegion:(NSInteger)region {
    if (region < 0 || region >= (NSInteger)Core::NUM_SYSTEM_TITLE_REGIONS) return nil;
    [SystemTitlesCacheLock() lock];
    NSString* cached = g_homeMenuPathCache[@(region)];
    [SystemTitlesCacheLock() unlock];
    if (cached) return cached.length ? cached : nil;
    PrepareUserDirectory();
    std::string path = Core::GetHomeMenuNcchPath((u32)region);
    NSString* result = (!path.empty() && FileUtil::Exists(path))
        ? [NSString stringWithUTF8String:path.c_str()] : nil;
    [SystemTitlesCacheLock() lock];
    if (!g_homeMenuPathCache) g_homeMenuPathCache = [NSMutableDictionary dictionary];
    g_homeMenuPathCache[@(region)] = result ?: @"";
    [SystemTitlesCacheLock() unlock];
    return result;
}

+ (NSString*)articSetupPathForAddress:(NSString*)address new3DS:(BOOL)new3DS {
    NSString* host = [MKCoreSession normalizedHostAddress:address];
    if (!host) return nil;
    return [(new3DS ? @"articinin://" : @"articinio://")
        stringByAppendingString:host];
}

+ (NSArray<NSNumber*>*)systemTitlesInstalled {
    [SystemTitlesCacheLock() lock];
    NSArray<NSNumber*>* cached = g_systemTitlesCache;
    [SystemTitlesCacheLock() unlock];
    if (cached) return cached;
    PrepareUserDirectory();
    auto state = Core::AreSystemTitlesInstalled();
    NSArray<NSNumber*>* result = @[@(state.first), @(state.second)];
    [SystemTitlesCacheLock() lock];
    g_systemTitlesCache = result;
    [SystemTitlesCacheLock() unlock];
    return result;
}

@end
