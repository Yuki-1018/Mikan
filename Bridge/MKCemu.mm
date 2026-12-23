#import "MKCemu.h"
#import "MKPrefs.h"
#import <GameController/GameController.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <stdlib.h>
#import <string.h>
#import <sys/mman.h>
#import <unistd.h>

// MeloCafe/Cemu C API (from the pinned tree's iOS frontend interface).
// Only interpreter-safe entry points are resolved here. The JIT entry
// point exported by the core is deliberately never looked up.
typedef void (*MKCemuInitializeFn)(const char *, const char *, const char *,
                                   const char *, const char *);
typedef bool (*MKCemuSetInterpreterFn)(bool);
typedef unsigned long long (*MKCemuLoadFileFn)(const char *, bool);
typedef bool (*MKCemuLoadTitleFn)(uint64_t);
typedef void (*MKCemuVoidFn)(void);
typedef void (*MKCemuSetViewFn)(UIView *);
typedef void (*MKCemuSetWindowFn)(UIWindow *);
typedef void (*MKCemuUpdateMainSizeFn)(CGFloat, CGFloat, CGFloat);
typedef void (*MKCemuSetPadTouchFn)(CGFloat, CGFloat, bool);
typedef void (*MKCemuSetVisibleFn)(bool, bool);
typedef void (*MKCemuSetDRCFn)(bool);
typedef bool (*MKCemuOfferDonatedMemoryFn)(void *, uint64_t);

// Controller bridge structs (layout must match the core's C header).
typedef struct { float x, y; } MKGCVec2;
typedef struct { float x, y, z; } MKGCVec3;
typedef struct { float w, x, y, z; } MKGCQuat;
typedef struct {
    uint32_t buttons;
    MKGCVec2 leftStick, rightStick;
    float leftTrigger, rightTrigger;
} MKGCState;
typedef struct {
    MKGCVec3 accelerometer, gyroscope, orientation;
    MKGCQuat quaternion;
    double timestamp;
} MKGCMotion;
typedef MKGCState (*MKGCStateFn)(void *);
typedef MKGCMotion (*MKGCMotionFn)(void *);
typedef void (*MKGCRumbleFn)(void *, bool);
typedef void (*MKGCReleaseFn)(void *);
typedef struct {
    void *context;
    const char *display_name;
    uint8_t controllerType; // 0=GamePad(VPAD) 1=Pro 2=Classic 3=Wiimote
    MKGCStateFn poll_state;
    MKGCMotionFn poll_motion;
    MKGCRumbleFn rumble;
    MKGCReleaseFn release;
} MKGCDesc;
typedef void *(*MKGCAddFn)(const MKGCDesc *);
typedef void (*MKGCRemoveFn)(void *);
typedef void (*MKGCSetOrderFn)(void *const *, size_t);
typedef void (*MKGCNotifyFn)(void);

@interface MKCemuSession ()
@property (nonatomic, strong) NSURL *gameURL;
@property (nonatomic, weak) UIView *mainView;
@property (nonatomic, weak) UIView *padView;
@property (nonatomic) void *handle;
@property (nonatomic) BOOL started;
@property (nonatomic) MKGCState virtualState;
@property (nonatomic, strong) NSLock *stateLock;
@property (nonatomic) void *virtualHandle;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSValue *> *externalHandles;
@property (nonatomic) uint32_t keyboardButtons;
@property (nonatomic) BOOL inputSuspended;
@property (nonatomic) BOOL observingControllers;
@end

static MKCemuInitializeFn fnInitialize;
static MKCemuSetInterpreterFn fnSetInterpreter;
static MKCemuLoadFileFn fnLoadFile;
static MKCemuLoadTitleFn fnLoadTitle;
static MKCemuVoidFn fnRun, fnShutdown, fnUpdatePadSize;
static MKCemuSetViewFn fnSetMainView, fnSetPadView;
static MKCemuSetWindowFn fnSetMainWindow;
static MKCemuUpdateMainSizeFn fnUpdateMainSize;
static MKCemuSetPadTouchFn fnSetPadTouch;
static MKCemuSetVisibleFn fnSetVisible;
static MKCemuSetDRCFn fnSetDRCPrimary;
static MKGCAddFn fnGCAdd;
static MKGCRemoveFn fnGCRemove;
static MKGCSetOrderFn fnGCSetOrder;
static MKGCNotifyFn fnGCNotify;
static MKCemuOfferDonatedMemoryFn fnOfferDonatedMemory;
static BOOL gCoreInitialized;
static __weak MKCemuSession *gInputSession;

// File-backed guest RAM (upstream MeloCafe's GuestSwap): a 4 GiB
// MAP_SHARED file mapping offered to the core before initialize, so
// guest RAM pages can be evicted to disk instead of counting fully
// against the jetsam limit. Opt-in via the guestSwapEnabled user
// default (same key upstream uses), default off: it preallocates
// 4 GiB of disk. The mapping is kept for the life of the process;
// the core keeps the guest address-space pointer that long. The
// iOS 26 ExtensionKit RAM-donor appex upstream prefers is not
// ported (see docs/WIIU.md); this is the fallback that needs no
// app extension.
static void *gGuestSwapBase;

static void MKPrepareGuestSwap(void) {
    if (gGuestSwapBase || !fnOfferDonatedMemory) return;
    if (![NSUserDefaults.standardUserDefaults boolForKey:@"guestSwapEnabled"])
        return;
    const size_t size = (size_t)0x100000000ULL; // core requires exactly 4 GiB
    NSString *tmpl = [NSTemporaryDirectory()
        stringByAppendingPathComponent:@"Mikan-swap.XXXXXX"];
    char *path = strdup(tmpl.fileSystemRepresentation);
    int fd = mkstemp(path);
    if (fd < 0) { free(path); return; }
    unlink(path); // descriptor + mapping keep the file alive
    free(path);
    // Reserve disk blocks up front so a sparse file cannot run out
    // of space during play.
    fstore_t alloc = {F_ALLOCATEALL, F_PEOFPOSMODE, 0, (off_t)size, 0};
    void *base = MAP_FAILED;
    if (fcntl(fd, F_PREALLOCATE, &alloc) == 0 &&
        alloc.fst_bytesalloc >= (off_t)size &&
        ftruncate(fd, (off_t)size) == 0)
        base = mmap(NULL, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (base == MAP_FAILED) return;
    if (!fnOfferDonatedMemory(base, size)) {
        munmap(base, size);
        return;
    }
    gGuestSwapBase = base;
}

static void *MKSym(void *handle, const char *name) {
    return dlsym(handle, name);
}

@implementation MKCemuSession

+ (NSURL *)frameworkURL {
    return [NSBundle.mainBundle.privateFrameworksURL
        URLByAppendingPathComponent:@"melocafe.framework/melocafe"];
}

+ (BOOL)coreAvailable {
    return [NSFileManager.defaultManager
        fileExistsAtPath:self.frameworkURL.path];
}

+ (NSURL *)userDataDirectory {
    NSURL *docs = [NSFileManager.defaultManager
        URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [[docs URLByAppendingPathComponent:@"Systems" isDirectory:YES]
        URLByAppendingPathComponent:@"wiiu" isDirectory:YES];
    for (NSString *sub in @[@"mlc01", @"graphicPacks", @"shaderCache"]) {
        [NSFileManager.defaultManager
            createDirectoryAtURL:[dir URLByAppendingPathComponent:sub isDirectory:YES]
            withIntermediateDirectories:YES attributes:nil error:nil];
    }
    NSURL *readme = [dir URLByAppendingPathComponent:@"README.txt"];
    if (![NSFileManager.defaultManager fileExistsAtPath:readme.path]) {
        NSString *text =
            @"Wii U (experimental, interpreter only)\n"
            @"======================================\n\n"
            @"Place files you prepared from your own console here:\n"
            @"  keys.txt       your Wii U keys (required for encrypted titles)\n"
            @"  mlc01/         saves, installed updates and DLC (Cemu layout)\n"
            @"  graphicPacks/  graphic packs / cheat packs you supply\n"
            @"Games (.wua/.wud/.wux/.rpx/.wuhb) are imported from the library;\n"
            @"a .wua can bundle base game + update + DLC. Mikan bundles no\n"
            @"keys, firmware, or games. There are no save states on Wii U;\n"
            @"use in-game saves. Many games also need the\n"
            @"increased-memory-limit entitlement in the signed build.\n";
        [text writeToURL:readme atomically:YES
                encoding:NSUTF8StringEncoding error:nil];
    }
    return dir;
}

- (instancetype)initWithGameURL:(NSURL *)gameURL {
    if (self = [super init]) {
        _gameURL = gameURL;
        _stateLock = [NSLock new];
        _externalHandles = [NSMutableDictionary dictionary];
    }
    return self;
}

- (BOOL)loadCoreWithError:(NSError **)error {
    if (self.handle) return YES;
    void *handle = dlopen(MKCemuSession.frameworkURL.path.UTF8String,
                          RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        if (error) *error = [NSError errorWithDomain:@"MKCemu" code:1 userInfo:@{
            NSLocalizedDescriptionKey: [NSString stringWithUTF8String:dlerror() ?: "melocafe framework missing"]}];
        return NO;
    }
    self.handle = handle;
    fnInitialize = (MKCemuInitializeFn)MKSym(handle, "CemuInitialize");
    fnSetInterpreter = (MKCemuSetInterpreterFn)MKSym(handle, "SetInterpreter");
    fnLoadFile = (MKCemuLoadFileFn)MKSym(handle, "CemuLoadFile");
    fnLoadTitle = (MKCemuLoadTitleFn)MKSym(handle, "CemuLoadTitle");
    fnRun = (MKCemuVoidFn)MKSym(handle, "CemuRun");
    fnShutdown = (MKCemuVoidFn)MKSym(handle, "CemuShutdown");
    fnUpdatePadSize = (MKCemuVoidFn)MKSym(handle, "CemuUIKit_UpdatePadWindowSize");
    fnSetMainView = (MKCemuSetViewFn)MKSym(handle, "CemuUIKit_SetMainView");
    fnSetPadView = (MKCemuSetViewFn)MKSym(handle, "CemuUIKit_SetPadView");
    fnSetMainWindow = (MKCemuSetWindowFn)MKSym(handle, "CemuUIKit_SetMainWindow");
    fnUpdateMainSize = (MKCemuUpdateMainSizeFn)MKSym(handle, "CemuUIKit_UpdateMainWindowSize");
    fnSetPadTouch = (MKCemuSetPadTouchFn)MKSym(handle, "CemuUIKit_SetPadTouch");
    fnSetVisible = (MKCemuSetVisibleFn)MKSym(handle, "CemuUIKit_SetVisibleOutputs");
    fnSetDRCPrimary = (MKCemuSetDRCFn)MKSym(handle, "CemuUIKit_SetDRCPrimary");
    fnGCAdd = (MKGCAddFn)MKSym(handle, "GCControllerBridge_add");
    fnGCRemove = (MKGCRemoveFn)MKSym(handle, "GCControllerBridge_remove");
    fnGCSetOrder = (MKGCSetOrderFn)MKSym(handle, "GCControllerBridge_setOrder");
    fnGCNotify = (MKGCNotifyFn)MKSym(handle, "GCControllerBridge_notifyChanged");
    fnOfferDonatedMemory = (MKCemuOfferDonatedMemoryFn)MKSym(handle, "offer_donated_memory");
    if (!fnInitialize || !fnLoadFile || !fnRun || !fnSetMainView || !fnSetPadView) {
        if (error) *error = [NSError errorWithDomain:@"MKCemu" code:2 userInfo:@{
            NSLocalizedDescriptionKey: @"melocafe framework is missing required symbols"}];
        return NO;
    }
    return YES;
}

#pragma mark - Controllers

static MKGCState MKPollVirtual(void *context) {
    MKCemuSession *self = (__bridge MKCemuSession *)context;
    MKGCState state;
    memset(&state, 0, sizeof(state));
    if (self.inputSuspended) return state;
    [self.stateLock lock];
    state = self.virtualState;
    state.buttons |= self.keyboardButtons;
    if (self.keyboardButtons & (1u << 6)) state.leftTrigger = 1;
    if (self.keyboardButtons & (1u << 7)) state.rightTrigger = 1;
    [self.stateLock unlock];
    return state;
}

static MKGCState MKPollExternal(void *context) {
    GCController *controller = (__bridge GCController *)context;
    GCExtendedGamepad *pad = controller.extendedGamepad;
    MKGCState s;
    memset(&s, 0, sizeof(s));
    if (!pad || gInputSession.inputSuspended) return s;
    // Remapped per MKPrefs (system "wiiu"): physical input ->
    // GamePad bit, JP/US swap applied, stick directions digital.
    struct { NSString *inputID; BOOL pressed; } map[] = {
        {@"A", pad.buttonA.isPressed}, {@"B", pad.buttonB.isPressed},
        {@"X", pad.buttonX.isPressed}, {@"Y", pad.buttonY.isPressed},
        {@"L", pad.leftShoulder.isPressed},
        {@"R", pad.rightShoulder.isPressed},
        {@"ZL", pad.leftTrigger.value > 0.1f},
        {@"ZR", pad.rightTrigger.value > 0.1f},
        {@"menu", pad.buttonMenu.isPressed},
        {@"options", pad.buttonOptions.isPressed},
        {@"home", pad.buttonHome.isPressed},
        {@"L3", pad.leftThumbstickButton.isPressed},
        {@"R3", pad.rightThumbstickButton.isPressed},
        {@"dpadUp", pad.dpad.up.isPressed},
        {@"dpadDown", pad.dpad.down.isPressed},
        {@"dpadLeft", pad.dpad.left.isPressed},
        {@"dpadRight", pad.dpad.right.isPressed},
        {@"leftStickUp", pad.leftThumbstick.yAxis.value > 0.5f},
        {@"leftStickDown", pad.leftThumbstick.yAxis.value < -0.5f},
        {@"leftStickLeft", pad.leftThumbstick.xAxis.value < -0.5f},
        {@"leftStickRight", pad.leftThumbstick.xAxis.value > 0.5f},
        {@"rightStickUp", pad.rightThumbstick.yAxis.value > 0.5f},
        {@"rightStickDown", pad.rightThumbstick.yAxis.value < -0.5f},
        {@"rightStickLeft", pad.rightThumbstick.xAxis.value < -0.5f},
        {@"rightStickRight", pad.rightThumbstick.xAxis.value > 0.5f},
    };
    for (auto &entry : map) {
        if (!entry.pressed) continue;
        NSInteger target = [MKPrefs targetForInput:entry.inputID
                                            system:@"wiiu"
                                              kind:MKInputKindController];
        target = [MKPrefs swappedTarget:target system:@"wiiu"];
        if (target >= 0) s.buttons |= (1u << (unsigned)target);
    }
    BOOL swap = [MKPrefs stickSwapForSystem:@"wiiu"];
    GCControllerDirectionPad *left = swap ? pad.rightThumbstick
                                          : pad.leftThumbstick;
    GCControllerDirectionPad *right = swap ? pad.leftThumbstick
                                           : pad.rightThumbstick;
    s.leftStick = {(float)left.xAxis.value, (float)left.yAxis.value};
    s.rightStick = {(float)right.xAxis.value, (float)right.yAxis.value};
    // Analog trigger values follow whichever physical trigger is
    // assigned to ZL/ZR (digital bit above covers remapped ones).
    if ([MKPrefs targetForInput:@"ZL" system:@"wiiu"
                            kind:MKInputKindController] == 6)
        s.leftTrigger = (float)pad.leftTrigger.value;
    if ([MKPrefs targetForInput:@"ZR" system:@"wiiu"
                            kind:MKInputKindController] == 7)
        s.rightTrigger = (float)pad.rightTrigger.value;
    return s;
}

- (void)registerControllers {
    if (!fnGCAdd) return; // core SDL input still sees external pads
    if (!self.virtualHandle) {
        MKGCDesc desc;
        memset(&desc, 0, sizeof(desc));
        desc.context = (__bridge void *)self;
        desc.display_name = "Mikan Virtual GamePad";
        desc.controllerType = 0; // GamePad
        desc.poll_state = MKPollVirtual;
        self.virtualHandle = fnGCAdd(&desc);
    }
    for (GCController *controller in GCController.controllers) {
        if (!controller.extendedGamepad) continue;
        NSString *key = [NSString stringWithFormat:@"%p", controller];
        if (self.externalHandles[key]) continue;
        MKGCDesc desc;
        memset(&desc, 0, sizeof(desc));
        desc.context = (__bridge_retained void *)controller;
        desc.display_name = (controller.vendorName ?: @"Controller").UTF8String;
        desc.controllerType = 1; // Pro Controller (virtual pad is GamePad)
        desc.poll_state = MKPollExternal;
        desc.release = [](void *context) {
            CFRelease(context);
        };
        void *handle = fnGCAdd(&desc);
        if (handle) self.externalHandles[key] = [NSValue valueWithPointer:handle];
        else CFRelease(desc.context);
    }
    // Deterministic order: virtual GamePad first, then external
    // pads in GCController connect order.
    NSMutableArray<NSValue *> *order = [NSMutableArray array];
    if (self.virtualHandle) [order addObject:[NSValue valueWithPointer:self.virtualHandle]];
    for (GCController *controller in GCController.controllers) {
        NSValue *handle = self.externalHandles[
            [NSString stringWithFormat:@"%p", controller]];
        if (handle) [order addObject:handle];
    }
    if (fnGCSetOrder && order.count) {
        void **handles = (void **)malloc(sizeof(void *) * order.count);
        for (NSUInteger i = 0; i < order.count; i++)
            handles[i] = order[i].pointerValue;
        fnGCSetOrder(handles, order.count);
        free(handles);
    }
    if (fnGCNotify) fnGCNotify();
}

- (void)controllerConnected:(NSNotification *)note {
    [self registerControllers];
}

- (void)controllerDisconnected:(NSNotification *)note {
    GCController *controller = note.object;
    NSString *key = [NSString stringWithFormat:@"%p", controller];
    NSValue *handle = self.externalHandles[key];
    if (handle && fnGCRemove) {
        fnGCRemove(handle.pointerValue);
        [self.externalHandles removeObjectForKey:key];
    }
    // Re-register to refresh the order without the departed pad;
    // its poll state can no longer stick in the core.
    [self registerControllers];
}

- (void)observeControllers {
    if (self.observingControllers) return;
    self.observingControllers = YES;
    gInputSession = self;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(controllerConnected:)
        name:GCControllerDidConnectNotification object:nil];
    [center addObserver:self selector:@selector(controllerDisconnected:)
        name:GCControllerDidDisconnectNotification object:nil];
}

- (void)setKeyboardButton:(NSInteger)bit pressed:(BOOL)pressed {
    if (bit < 0 || bit > 19) return;
    [self.stateLock lock];
    if (pressed) self.keyboardButtons |= (1u << (unsigned)bit);
    else self.keyboardButtons &= ~(1u << (unsigned)bit);
    [self.stateLock unlock];
}

- (void)clearVirtualInput {
    [self.stateLock lock];
    MKGCState zero;
    memset(&zero, 0, sizeof(zero));
    self.virtualState = zero;
    self.keyboardButtons = 0;
    [self.stateLock unlock];
}

- (void)setInputSuspended:(BOOL)suspended {
    _inputSuspended = suspended;
    if (suspended) [self clearVirtualInput];
}

- (void)setVirtualButton:(NSInteger)bit pressed:(BOOL)pressed {
    [self.stateLock lock];
    MKGCState s = self.virtualState;
    if (pressed) s.buttons |= (1u << bit); else s.buttons &= ~(1u << bit);
    if (bit == 6) s.leftTrigger = pressed ? 1 : 0;
    if (bit == 7) s.rightTrigger = pressed ? 1 : 0;
    self.virtualState = s;
    [self.stateLock unlock];
}

- (void)setVirtualLeftStick:(CGPoint)stick rightStick:(CGPoint)rightStick {
    [self.stateLock lock];
    MKGCState s = self.virtualState;
    s.leftStick = {(float)stick.x, (float)stick.y};
    s.rightStick = {(float)rightStick.x, (float)rightStick.y};
    self.virtualState = s;
    [self.stateLock unlock];
}

#pragma mark - Lifecycle

- (BOOL)startWithMainView:(UIView *)mainView
                  padView:(UIView *)padView
                   window:(UIWindow *)window
                    error:(NSError **)error {
    if (![self loadCoreWithError:error]) return NO;
    self.mainView = mainView;
    self.padView = padView;
    // Interpreter only, always. (Multicore interpreter in the core.)
    if (fnSetInterpreter) fnSetInterpreter(true);
    if (!gCoreInitialized) {
        MKPrepareGuestSwap(); // must precede CemuInitialize
        NSString *dir = MKCemuSession.userDataDirectory.path;
        NSString *exec = NSBundle.mainBundle.executablePath ?: @"";
        fnInitialize(exec.UTF8String, dir.UTF8String, dir.UTF8String,
                     dir.UTF8String, dir.UTF8String);
        gCoreInitialized = YES;
    }
    if (fnSetMainWindow && window) fnSetMainWindow(window);
    fnSetMainView(mainView);
    fnSetPadView(padView);
    [self updateViewSizes];
    [self setVisibleTV:YES pad:YES drcPrimary:NO];
    [self observeControllers];
    [self registerControllers];

    unsigned long long titleId = fnLoadFile(self.gameURL.path.UTF8String, true);
    if (titleId == (unsigned long long)-1) {
        if (error) *error = [NSError errorWithDomain:@"MKCemu" code:3 userInfo:@{
            NSLocalizedDescriptionKey: NSLocalizedString(@"wiiu.loadFailed", nil)}];
        return NO;
    }
    // Title files return their base title id (updates/DLC in mlc01 or in
    // the same .wua are applied by the core); standalone .rpx returns 0
    // and is already prepared.
    if (titleId != 0 && fnLoadTitle && !fnLoadTitle(titleId)) {
        if (error) *error = [NSError errorWithDomain:@"MKCemu" code:4 userInfo:@{
            NSLocalizedDescriptionKey: NSLocalizedString(@"wiiu.loadFailed", nil)}];
        return NO;
    }
    self.started = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        fnRun();
    });
    return YES;
}

- (void)setPadTouchPoint:(CGPoint)point down:(BOOL)down {
    if (fnSetPadTouch) fnSetPadTouch(point.x, point.y, down);
}

- (void)setVisibleTV:(BOOL)tv pad:(BOOL)pad drcPrimary:(BOOL)drcPrimary {
    if (fnSetVisible) fnSetVisible(tv, pad);
    if (fnSetDRCPrimary) fnSetDRCPrimary(drcPrimary);
}

- (void)updateViewSizes {
    if (fnUpdateMainSize && self.mainView) {
        CGSize size = self.mainView.bounds.size;
        fnUpdateMainSize(size.width, size.height,
                         self.mainView.window.screen.nativeScale
                             ?: UIScreen.mainScreen.nativeScale);
    }
    if (fnUpdatePadSize) fnUpdatePadSize();
}

- (void)shutdown {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    self.observingControllers = NO;
    [self clearVirtualInput];
    if (fnGCRemove) {
        if (self.virtualHandle) { fnGCRemove(self.virtualHandle); self.virtualHandle = NULL; }
        for (NSValue *value in self.externalHandles.allValues)
            fnGCRemove(value.pointerValue);
        [self.externalHandles removeAllObjects];
        if (fnGCNotify) fnGCNotify();
    }
    if (self.started && fnShutdown) fnShutdown();
    self.started = NO;
    [self setVisibleTV:NO pad:NO drcPrimary:NO];
}

@end
