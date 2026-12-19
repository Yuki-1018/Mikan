#import "MKRetroPlayViewController.h"
#import "MKSystem.h"
#import "MKLibretro.h"
#import "MKPrefs.h"
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <AVFoundation/AVFoundation.h>
#import <GameController/GameController.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

// Play screen for libretro systems: Metal texture presentation of the
// core's software framebuffer (nearest-neighbour, aspect-correct),
// AVAudioEngine playback with a small ring buffer, touch controls,
// external controllers, pause menu (states, speed, reset), and a debug
// performance overlay. All features are free, like the 3DS side.
@interface MKRetroPlayViewController () <UIDocumentPickerDelegate>
@property (nonatomic, strong) MKSystem *system;
@property (nonatomic, strong) NSURL *gameURL;
@property (nonatomic, strong) MKLibretroSession *session;
@property (nonatomic, strong) CAMetalLayer *metalLayer;
@property (nonatomic, strong) id<MTLDevice> device;
@property (nonatomic, strong) id<MTLCommandQueue> queue;
@property (nonatomic, strong) id<MTLTexture> texture;
@property (nonatomic) NSUInteger textureWidth, textureHeight;
@property (nonatomic, strong) AVAudioEngine *audioEngine;
@property (nonatomic, strong) AVAudioSourceNode *audioNode;
@property (nonatomic, strong) NSMutableData *audioRing;
@property (nonatomic, strong) NSLock *audioLock;
@property (nonatomic, strong) UILabel *debugLabel;
@property (nonatomic) NSTimeInterval lastFrameTime;
@property (nonatomic) double measuredFPS;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *cheats;
// Drag-to-position layout (per system + orientation, via MKPrefs).
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIView *> *layoutControls;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSValue *> *layoutDefaults;
@property (nonatomic) BOOL editingLayout;
@property (nonatomic, strong) UIView *layoutEditBarView;
@end

static const void *MKLayoutIDKey = &MKLayoutIDKey;

@implementation MKRetroPlayViewController

- (instancetype)initWithSystem:(MKSystem *)system gameURL:(NSURL *)url {
    if (self = [super init]) { _system = system; _gameURL = url; }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.device = MTLCreateSystemDefaultDevice();
    self.queue = [self.device newCommandQueue];
    self.metalLayer = [CAMetalLayer layer];
    self.metalLayer.device = self.device;
    self.metalLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    self.metalLayer.contentsGravity = kCAGravityResizeAspect;
    self.metalLayer.magnificationFilter = kCAFilterNearest;
    [self.view.layer addSublayer:self.metalLayer];

    self.debugLabel = [UILabel new];
    self.debugLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
    self.debugLabel.textColor = UIColor.whiteColor;
    self.debugLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];
    self.debugLabel.numberOfLines = 0;
    self.debugLabel.hidden = ![NSUserDefaults.standardUserDefaults boolForKey:@"MKPerfOverlay"];
    [self.view addSubview:self.debugLabel];

    [self applySavedSkin];
    [self buildControls];
    [self applyFilter];
    [self startAudio];
    [self startSession];
    [NSNotificationCenter.defaultCenter addObserver:self
        selector:@selector(controllerConnected:)
        name:GCControllerDidConnectNotification object:nil];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect safe = self.view.safeAreaLayoutGuide.layoutFrame;
    double aspect = self.session.aspectRatio > 0 ? self.session.aspectRatio : 4.0 / 3.0;
    CGFloat w = safe.size.width, h = w / aspect;
    CGFloat maxH = safe.size.height * 0.62;
    if (h > maxH) { h = maxH; w = h * aspect; }
    self.metalLayer.frame = CGRectMake(safe.origin.x + (safe.size.width - w) / 2,
                                       safe.origin.y, w, h);
    self.metalLayer.drawableSize = CGSizeMake(MAX(2, w * UIScreen.mainScreen.nativeScale),
                                               MAX(2, h * UIScreen.mainScreen.nativeScale));
    [self.debugLabel sizeToFit];
    self.debugLabel.frame = CGRectMake(safe.origin.x + 6, safe.origin.y + 4,
                                       self.debugLabel.frame.size.width,
                                       self.debugLabel.frame.size.height);
}

- (void)startSession {
    self.session = [[MKLibretroSession alloc] initWithSystem:self.system gameURL:self.gameURL];
    __weak typeof(self) weakSelf = self;
    self.session.onFrame = ^(NSData *bgra, NSUInteger w, NSUInteger h) {
        [weakSelf presentFrame:bgra width:w height:h];
    };
    self.session.onAudio = ^(NSData *pcm, NSUInteger frames) {
        [weakSelf enqueueAudio:pcm];
    };
    NSError *error = nil;
    if (![self.session startWithError:&error]) {
        UIAlertController *alert = [UIAlertController
            alertControllerWithTitle:NSLocalizedString(@"retro.loadFailed", nil)
            message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.ok", nil)
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [weakSelf dismissViewControllerAnimated:YES completion:nil];
            }]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [self loadCheats];
    [self becomeFirstResponder];
    [self.view setNeedsLayout];
}

- (void)presentFrame:(NSData *)bgra width:(NSUInteger)w height:(NSUInteger)h {
    if (w == 0 || h == 0 || w > 8192 || h > 8192 ||
        bgra.length < w * h * 4) return;
    NSTimeInterval now = CACurrentMediaTime();
    if (self.lastFrameTime > 0) {
        double instant = 1.0 / MAX(0.001, now - self.lastFrameTime);
        self.measuredFPS = self.measuredFPS * 0.9 + instant * 0.1;
    }
    self.lastFrameTime = now;
    if (!self.texture || self.textureWidth != w || self.textureHeight != h) {
        MTLTextureDescriptor *desc = [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
            width:w height:h mipmapped:NO];
        desc.usage = MTLTextureUsageShaderRead;
        self.texture = [self.device newTextureWithDescriptor:desc];
        self.textureWidth = w; self.textureHeight = h;
    }
    [self.texture replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0
                      withBytes:bgra.bytes bytesPerRow:w * 4];
    id<CAMetalDrawable> drawable = [self.metalLayer nextDrawable];
    if (!drawable) return;
    id<MTLCommandBuffer> buffer = [self.queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [buffer blitCommandEncoder];
    // Blit source must fit the drawable (small window + large frame).
    NSUInteger copyW = MIN(w, drawable.texture.width);
    NSUInteger copyH = MIN(h, drawable.texture.height);
    [blit copyFromTexture:self.texture sourceSlice:0 sourceLevel:0
             sourceOrigin:MTLOriginMake(0, 0, 0)
               sourceSize:MTLSizeMake(copyW, copyH, 1)
                toTexture:drawable.texture destinationSlice:0 destinationLevel:0
        destinationOrigin:MTLOriginMake(0, 0, 0)];
    [blit endEncoding];
    [buffer presentDrawable:drawable];
    [buffer commit];
    if (!self.debugLabel.hidden) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self.debugLabel.text = [NSString stringWithFormat:@" %@  %.1f fps  %lux%lu  %.2fx ",
                self.system.displayName, self.measuredFPS,
                (unsigned long)w, (unsigned long)h, self.session.speedMultiplier];
            [self.view setNeedsLayout];
        });
    }
}

#pragma mark - Audio

- (void)startAudio {
    self.audioRing = [NSMutableData data];
    self.audioLock = [NSLock new];
    self.audioEngine = [AVAudioEngine new];
    AVAudioFormat *format = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16
        sampleRate:48000 channels:2 interleaved:YES];
    __weak typeof(self) weakSelf = self;
    self.audioNode = [[AVAudioSourceNode alloc] initWithFormat:format
        renderBlock:^OSStatus(BOOL *isSilence, const AudioTimeStamp *ts,
                              AVAudioFrameCount frameCount, AudioBufferList *output) {
        (void)ts;
        NSUInteger needed = frameCount * 4;
        [weakSelf.audioLock lock];
        NSUInteger available = MIN(needed, weakSelf.audioRing.length);
        if (available) memcpy(output->mBuffers[0].mData, weakSelf.audioRing.bytes, available);
        if (available < needed)
            memset((uint8_t *)output->mBuffers[0].mData + available, 0, needed - available);
        [weakSelf.audioRing replaceBytesInRange:NSMakeRange(0, available)
                                      withBytes:NULL length:0];
        [weakSelf.audioLock unlock];
        *isSilence = available == 0;
        return noErr;
    }];
    [self.audioEngine attachNode:self.audioNode];
    [self.audioEngine connect:self.audioNode to:self.audioEngine.mainMixerNode format:format];
    [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:nil];
    [AVAudioSession.sharedInstance setActive:YES error:nil];
    [self.audioEngine startAndReturnError:nil];
}

- (void)enqueueAudio:(NSData *)pcm {
    // Cores report their own sample rate; the common retro cores output
    // near 32-48 kHz. Resample linearly to 48 kHz when needed.
    double rate = self.session.sampleRate;
    if (!(rate >= 8000 && rate <= 192000)) rate = 48000;
    if (pcm.length < 4) return;
    NSData *out = pcm;
    if (fabs(rate - 48000) > 100) {
        NSUInteger inFrames = pcm.length / 4;
        NSUInteger outFrames = (NSUInteger)(inFrames * 48000.0 / rate);
        NSMutableData *resampled = [NSMutableData dataWithLength:outFrames * 4];
        const int16_t *in = pcm.bytes;
        int16_t *dst = resampled.mutableBytes;
        for (NSUInteger i = 0; i < outFrames; i++) {
            double pos = i * rate / 48000.0;
            NSUInteger j = MIN((NSUInteger)pos, inFrames - 1);
            dst[i*2] = in[j*2]; dst[i*2+1] = in[j*2+1];
        }
        out = resampled;
    }
    [self.audioLock lock];
    [self.audioRing appendData:out];
    if (self.audioRing.length > 48000 * 4 / 2) // cap latency at ~0.5 s
        [self.audioRing replaceBytesInRange:
            NSMakeRange(0, self.audioRing.length - 48000 * 4 / 2) withBytes:NULL length:0];
    [self.audioLock unlock];
}

#pragma mark - Controls

- (UIButton *)buttonWithTitle:(NSString *)title retroButton:(MKRetroButton)button
                        frame:(CGRect)frame {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = frame;
    b.autoresizingMask = UIViewAutoresizingFlexibleTopMargin |
                         UIViewAutoresizingFlexibleLeftMargin |
                         UIViewAutoresizingFlexibleRightMargin;
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    b.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12];
    b.layer.cornerRadius = frame.size.height / 2;
    b.layer.borderWidth = 1;
    b.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
    b.tag = button;
    [b addTarget:self action:@selector(buttonDown:) forControlEvents:UIControlEventTouchDown];
    [b addTarget:self action:@selector(buttonUp:)
        forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                         UIControlEventTouchCancel];
    UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(buttonDragged:)];
    drag.minimumPressDuration = 0.6;
    [b addGestureRecognizer:drag];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(buttonDragged:)];
    pan.minimumNumberOfTouches = 2;
    [b addGestureRecognizer:pan];
    [self.view addSubview:b];
    // Title in the ID keeps duplicate retro buttons (GC/Wii Z vs ZR,
    // N64 C-buttons) independently positionable.
    [self registerLayoutControl:b
        controlID:[NSString stringWithFormat:@"%ld-%@", (long)button, title]];
    return b;
}
- (void)buttonDown:(UIButton *)sender {
    if (self.editingLayout) return;
    [self.session setButton:[self mappedButton:(MKRetroButton)sender.tag] pressed:YES];
}
- (void)buttonUp:(UIButton *)sender {
    [self.session setButton:[self mappedButton:(MKRetroButton)sender.tag] pressed:NO];
}

#pragma mark - Controller layout editing (all libretro systems)

- (BOOL)layoutPortrait {
    CGSize size = self.view.bounds.size;
    if (size.width < 1) size = UIScreen.mainScreen.bounds.size;
    return size.height >= size.width;
}
- (void)registerLayoutControl:(UIView *)view controlID:(NSString *)controlID {
    if (!self.layoutControls) {
        self.layoutControls = [NSMutableDictionary dictionary];
        self.layoutDefaults = [NSMutableDictionary dictionary];
    }
    objc_setAssociatedObject(view, MKLayoutIDKey, controlID,
                             OBJC_ASSOCIATION_COPY_NONATOMIC);
    self.layoutControls[controlID] = view;
    self.layoutDefaults[controlID] = [NSValue valueWithCGPoint:view.center];
    CGSize size = UIScreen.mainScreen.bounds.size;
    CGPoint offset = [MKPrefs controlLayoutOffsetForSystem:self.system.identifier
                                                 controlID:controlID
                                                  portrait:size.height >= size.width];
    view.center = CGPointMake(view.center.x + offset.x * size.width,
                              view.center.y + offset.y * size.height);
}
- (void)saveLayoutForControl:(UIView *)view {
    NSString *controlID = objc_getAssociatedObject(view, MKLayoutIDKey);
    NSValue *def = self.layoutDefaults[controlID];
    if (!controlID || !def) return;
    CGSize size = self.view.bounds.size;
    if (size.width < 1 || size.height < 1) return;
    CGPoint d = def.CGPointValue;
    [MKPrefs setControlLayoutOffset:
        CGPointMake((view.center.x - d.x) / size.width,
                    (view.center.y - d.y) / size.height)
                          forSystem:self.system.identifier
                          controlID:controlID
                           portrait:[self layoutPortrait]];
}
- (void)resetControllerLayout {
    [MKPrefs resetControlLayoutForSystem:self.system.identifier
                                portrait:[self layoutPortrait]];
    for (NSString *controlID in self.layoutControls) {
        NSValue *def = self.layoutDefaults[controlID];
        if (def) self.layoutControls[controlID].center = def.CGPointValue;
    }
}
- (void)enterLayoutEditing {
    self.editingLayout = YES;
    self.session.paused = YES;
    // Single-finger drag for every control while editing.
    for (UIView *view in self.layoutControls.allValues) {
        BOOL hasEditPan = NO;
        for (UIGestureRecognizer *g in view.gestureRecognizers)
            if (g.view == view && [g isKindOfClass:UIPanGestureRecognizer.class] &&
                ((UIPanGestureRecognizer *)g).minimumNumberOfTouches == 1 &&
                view.tag != 9001 && view.tag != 9002)
                hasEditPan = YES;
        if (!hasEditPan && view.tag != 9001 && view.tag != 9002) {
            UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
                initWithTarget:self action:@selector(editDragged:)];
            [view addGestureRecognizer:pan];
        }
    }
    UIView *bar = [UIView new];
    bar.backgroundColor = [UIColor colorWithWhite:0 alpha:0.75];
    bar.frame = CGRectMake(0, 0, self.view.bounds.size.width, 104);
    bar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UILabel *hint = [UILabel new];
    hint.text = NSLocalizedString(@"layout.hint", nil);
    hint.textColor = UIColor.whiteColor;
    hint.font = [UIFont systemFontOfSize:13];
    hint.numberOfLines = 2;
    hint.frame = CGRectMake(12, 8, bar.bounds.size.width - 24, 44);
    hint.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [bar addSubview:hint];
    UIButton *reset = [UIButton buttonWithType:UIButtonTypeSystem];
    [reset setTitle:NSLocalizedString(@"layout.reset", nil)
           forState:UIControlStateNormal];
    reset.frame = CGRectMake(12, 54, 110, 44);
    [reset addTarget:self action:@selector(resetControllerLayout)
        forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:reset];
    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    [done setTitle:NSLocalizedString(@"layout.done", nil)
          forState:UIControlStateNormal];
    done.frame = CGRectMake(bar.bounds.size.width - 122, 54, 110, 44);
    done.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [done addTarget:self action:@selector(exitLayoutEditing)
        forControlEvents:UIControlEventTouchUpInside];
    [bar addSubview:done];
    [self.view addSubview:bar];
    self.layoutEditBarView = bar;
}
- (void)editDragged:(UIPanGestureRecognizer *)gesture {
    if (!self.editingLayout) return;
    UIView *view = gesture.view;
    CGPoint t = [gesture translationInView:self.view];
    view.center = CGPointMake(view.center.x + t.x, view.center.y + t.y);
    [gesture setTranslation:CGPointZero inView:self.view];
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled)
        [self saveLayoutForControl:view];
}
- (void)exitLayoutEditing {
    self.editingLayout = NO;
    [self.layoutEditBarView removeFromSuperview];
    self.layoutEditBarView = nil;
    self.session.paused = NO;
}
- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    // Rebuild controls for the new orientation so per-orientation
    // saved offsets apply to the correct defaults.
    [coordinator animateAlongsideTransition:nil completion:^(__unused id ctx) {
        for (UIView *view in self.layoutControls.allValues)
            [view removeFromSuperview];
        self.layoutControls = nil;
        self.layoutDefaults = nil;
        [self buildControls];
        if (self.editingLayout) [self.view bringSubviewToFront:self.layoutEditBarView];
    }];
}

- (void)buildControls {
    // Per-system layouts matching the real hardware's button set and
    // arrangement (user directive 2026-12-18: no generic layout reuse).
    // GB/GBC: D-pad + B/A diagonal + SELECT/START, no shoulders.
    // GBA: same + L/R shoulders. NES: D-pad + B/A + SELECT/START.
    // SNES: D-pad + ABXY diamond + L/R + SELECT/START.
    // Later systems get their own: DS dual-screen+touch, N64 stick+C
    // buttons+Z, GC stick/C-stick/analog triggers, Wii Remote pointer,
    // Wii U GamePad dual screen, PSP stick+shapes, PS1/PS2 dual sticks
    // + shapes + L1/L2/R1/R2. 3DS keeps its own play screen.
    CGFloat W = UIScreen.mainScreen.bounds.size.width;
    CGFloat H = UIScreen.mainScreen.bounds.size.height;
    CGFloat base = H - 210;
    NSString *sys = self.system.identifier;
    BOOL diamond = [sys isEqualToString:@"snes"] || [sys isEqualToString:@"nds"];
    BOOL playstation = [sys isEqualToString:@"psx"] || [sys isEqualToString:@"ps2"] ||
                       [sys isEqualToString:@"psp"];
    BOOL gamecube = [sys isEqualToString:@"gc"];
    BOOL wii = [sys isEqualToString:@"wii"] || [sys isEqualToString:@"wiiu"];
    BOOL n64 = [sys isEqualToString:@"n64"];
    BOOL shoulders = diamond || [sys isEqualToString:@"gba"] || playstation ||
                     gamecube || wii || n64;
    // D-pad (all stage-1 systems)
    [self buttonWithTitle:@"▲" retroButton:MKRetroButtonUp frame:CGRectMake(70, base, 52, 52)];
    [self buttonWithTitle:@"▼" retroButton:MKRetroButtonDown frame:CGRectMake(70, base + 104, 52, 52)];
    [self buttonWithTitle:@"◀" retroButton:MKRetroButtonLeft frame:CGRectMake(18, base + 52, 52, 52)];
    [self buttonWithTitle:@"▶" retroButton:MKRetroButtonRight frame:CGRectMake(122, base + 52, 52, 52)];
    if (playstation) {
        // DualShock/DualSense + PSP: triangle/circle/cross/square diamond,
        // dual analog sticks (PSP: one stick), L1/R1 (+L2/R2 on PS1/PS2).
        [self buttonWithTitle:@"△" retroButton:MKRetroButtonX frame:CGRectMake(W - 122, base, 52, 52)];
        [self buttonWithTitle:@"□" retroButton:MKRetroButtonY frame:CGRectMake(W - 174, base + 52, 52, 52)];
        [self buttonWithTitle:@"○" retroButton:MKRetroButtonA frame:CGRectMake(W - 70, base + 52, 52, 52)];
        [self buttonWithTitle:@"×" retroButton:MKRetroButtonB frame:CGRectMake(W - 122, base + 104, 52, 52)];
        [self stickAtCenter:CGPointMake(96, base + 196) rightStick:NO];
        if (![sys isEqualToString:@"psp"])
            [self stickAtCenter:CGPointMake(W - 96, base + 196) rightStick:YES];
        if ([sys isEqualToString:@"ps2"]) {
            // DualShock 2 stick clicks (L3/R3), beside each stick.
            [self buttonWithTitle:@"L3" retroButton:MKRetroButtonL3
                            frame:CGRectMake(18, base + 150, 48, 36)];
            [self buttonWithTitle:@"R3" retroButton:MKRetroButtonR3
                            frame:CGRectMake(W - 66, base + 150, 48, 36)];
        }
    } else if (n64) {
        // N64: analog stick left-center, A/B, C-button diamond, Z trigger.
        [self stickAtCenter:CGPointMake(96, base + 120) rightStick:NO];
        [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 170, base + 96, 54, 54)];
        [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 104, base + 130, 60, 60)];
        [self buttonWithTitle:@"C▲" retroButton:MKRetroButtonX frame:CGRectMake(W - 96, base, 44, 44)];
        [self buttonWithTitle:@"C◀" retroButton:MKRetroButtonY frame:CGRectMake(W - 142, base + 44, 44, 44)];
        [self buttonWithTitle:@"C▶" retroButton:MKRetroButtonR2 frame:CGRectMake(W - 52, base + 44, 44, 44)];
        [self buttonWithTitle:@"C▼" retroButton:MKRetroButtonL2 frame:CGRectMake(W - 96, base + 88, 44, 44)];
        [self buttonWithTitle:@"Z" retroButton:MKRetroButtonL3
                        frame:CGRectMake(W/2 - 30, base - 56, 60, 40)];
    } else if (gamecube) {
        // GameCube: big A, kidney B/X/Y, C-stick, analog L/R + Z.
        [self stickAtCenter:CGPointMake(96, base + 60) rightStick:NO];
        [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 118, base + 44, 72, 72)];
        [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 178, base + 92, 48, 48)];
        [self buttonWithTitle:@"X" retroButton:MKRetroButtonX frame:CGRectMake(W - 52, base + 40, 48, 48)];
        [self buttonWithTitle:@"Y" retroButton:MKRetroButtonY frame:CGRectMake(W - 122, base - 6, 48, 48)];
        [self stickAtCenter:CGPointMake(W - 96, base + 190) rightStick:YES];
        [self buttonWithTitle:@"Z" retroButton:MKRetroButtonR2
                        frame:CGRectMake(W - 82, base - 104, 64, 36)];
    } else if (wii) {
        // Wii Remote (+Nunchuk stick) / Wii U GamePad ABXY.
        [self stickAtCenter:CGPointMake(96, base + 150) rightStick:NO];
        [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 110, base + 20, 64, 64)];
        [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 176, base + 84, 52, 52)];
        [self buttonWithTitle:@"1" retroButton:MKRetroButtonY frame:CGRectMake(W - 120, base + 130, 48, 48)];
        [self buttonWithTitle:@"2" retroButton:MKRetroButtonX frame:CGRectMake(W - 64, base + 130, 48, 48)];
        [self buttonWithTitle:@"+" retroButton:MKRetroButtonStart
                        frame:CGRectMake(W/2 + 20, H - 52, 90, 36)];
        [self buttonWithTitle:@"−" retroButton:MKRetroButtonSelect
                        frame:CGRectMake(W/2 - 110, H - 52, 90, 36)];
    } else if (diamond) {
        [self buttonWithTitle:@"X" retroButton:MKRetroButtonX frame:CGRectMake(W - 122, base, 52, 52)];
        [self buttonWithTitle:@"Y" retroButton:MKRetroButtonY frame:CGRectMake(W - 174, base + 52, 52, 52)];
        [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 70, base + 52, 52, 52)];
        [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 122, base + 104, 52, 52)];
    } else {
        // GB/GBC/GBA/NES: B lower-left, A upper-right diagonal pair.
        [self buttonWithTitle:@"B" retroButton:MKRetroButtonB frame:CGRectMake(W - 150, base + 84, 60, 60)];
        [self buttonWithTitle:@"A" retroButton:MKRetroButtonA frame:CGRectMake(W - 78, base + 36, 60, 60)];
    }
    if (shoulders) {
        NSString *lTitle = playstation ? @"L1" : @"L";
        NSString *rTitle = playstation ? @"R1" : @"R";
        [self buttonWithTitle:lTitle retroButton:MKRetroButtonL frame:CGRectMake(18, base - 56, 64, 40)];
        [self buttonWithTitle:rTitle retroButton:MKRetroButtonR frame:CGRectMake(W - 82, base - 56, 64, 40)];
        if ([sys isEqualToString:@"psx"] || [sys isEqualToString:@"ps2"] || wii) {
            [self buttonWithTitle:playstation ? @"L2" : @"ZL" retroButton:MKRetroButtonL2
                            frame:CGRectMake(18, base - 104, 64, 40)];
            [self buttonWithTitle:playstation ? @"R2" : @"ZR" retroButton:MKRetroButtonR2
                            frame:CGRectMake(W - 82, base - 104, 64, 40)];
        }
    }
    if (!wii) {
        [self buttonWithTitle:[sys isEqualToString:@"psp"] ? @"SELECT" : @"SELECT"
                    retroButton:MKRetroButtonSelect
                        frame:CGRectMake(W/2 - 110, H - 52, 90, 36)];
        [self buttonWithTitle:@"START" retroButton:MKRetroButtonStart
                        frame:CGRectMake(W/2 + 20, H - 52, 90, 36)];
    }
    UIButton *menu = [UIButton buttonWithType:UIButtonTypeSystem];
    menu.frame = CGRectMake(W/2 - 24, H - 108, 48, 44);
    menu.accessibilityLabel = NSLocalizedString(@"play.menu", nil);
    menu.autoresizingMask = UIViewAutoresizingFlexibleTopMargin |
                            UIViewAutoresizingFlexibleLeftMargin |
                            UIViewAutoresizingFlexibleRightMargin;
    [menu setImage:[UIImage systemImageNamed:@"line.3.horizontal"] forState:UIControlStateNormal];
    menu.tintColor = UIColor.whiteColor;
    [menu addTarget:self action:@selector(showMenu) forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *menuDrag = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(buttonDragged:)];
    menuDrag.minimumPressDuration = 0.6;
    [menu addGestureRecognizer:menuDrag];
    [self.view addSubview:menu];
    [self registerLayoutControl:menu controlID:@"menu"];
}


- (void)stickAtCenter:(CGPoint)center rightStick:(BOOL)right {
    UIView *baseView = [[UIView alloc] initWithFrame:
        CGRectMake(center.x - 55, center.y - 55, 110, 110)];
    baseView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    baseView.layer.cornerRadius = 55;
    baseView.layer.borderWidth = 1;
    baseView.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.3].CGColor;
    baseView.tag = right ? 9002 : 9001;
    UIView *knob = [[UIView alloc] initWithFrame:CGRectMake(35, 35, 40, 40)];
    knob.backgroundColor = [UIColor colorWithWhite:1 alpha:0.25];
    knob.layer.cornerRadius = 20;
    knob.userInteractionEnabled = NO;
    [baseView addSubview:knob];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(stickPanned:)];
    [baseView addGestureRecognizer:pan];
    UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc]
        initWithTarget:self action:@selector(buttonDragged:)];
    drag.minimumPressDuration = 0.6;
    [baseView addGestureRecognizer:drag];
    [self.view addSubview:baseView];
    [self registerLayoutControl:baseView
                      controlID:right ? @"stickR" : @"stickL"];
}
- (void)stickPanned:(UIPanGestureRecognizer *)gesture {
    UIView *baseView = gesture.view;
    if (self.editingLayout) {
        CGPoint t = [gesture translationInView:self.view];
        baseView.center = CGPointMake(baseView.center.x + t.x,
                                      baseView.center.y + t.y);
        [gesture setTranslation:CGPointZero inView:self.view];
        if (gesture.state == UIGestureRecognizerStateEnded ||
            gesture.state == UIGestureRecognizerStateCancelled)
            [self saveLayoutForControl:baseView];
        return;
    }
    UIView *knob = baseView.subviews.firstObject;
    CGPoint t = [gesture translationInView:baseView];
    CGFloat maxOffset = 35;
    CGFloat len = hypot(t.x, t.y);
    if (len > maxOffset) { t.x *= maxOffset / len; t.y *= maxOffset / len; }
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled) {
        knob.center = CGPointMake(55, 55);
        [self.session setAnalogX:0 y:0 rightStick:baseView.tag == 9002];
        return;
    }
    knob.center = CGPointMake(55 + t.x, 55 + t.y);
    [self.session setAnalogX:(float)(t.x / maxOffset)
                           y:(float)(t.y / maxOffset)
                  rightStick:baseView.tag == 9002];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self updatePointer:touches pressed:YES];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self updatePointer:touches pressed:YES];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self.session setPointerX:0 y:0 pressed:NO];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self.session setPointerX:0 y:0 pressed:NO];
}
- (void)updatePointer:(NSSet<UITouch *> *)touches pressed:(BOOL)pressed {
    if (![self.system.identifier isEqualToString:@"nds"]) return;
    UITouch *touch = touches.anyObject;
    CGPoint point = [touch locationInView:self.view];
    CGRect frame = self.metalLayer.frame;
    if (!CGRectContainsPoint(frame, point)) return;
    float x = (float)((point.x - frame.origin.x) / frame.size.width) * 2 - 1;
    float y = (float)((point.y - frame.origin.y) / frame.size.height) * 2 - 1;
    [self.session setPointerX:x y:y pressed:pressed];
}

- (void)controllerConnected:(NSNotification *)note {
    GCController *controller = note.object;
    GCExtendedGamepad *pad = controller.extendedGamepad;
    if (!pad) return;
    __weak typeof(self) weakSelf = self;
    pad.valueChangedHandler = ^(GCExtendedGamepad *gamepad, GCControllerElement *element) {
        MKLibretroSession *s = weakSelf.session;
        [s setButton:MKRetroButtonA pressed:gamepad.buttonA.pressed];
        [s setButton:MKRetroButtonB pressed:gamepad.buttonB.pressed];
        [s setButton:MKRetroButtonX pressed:gamepad.buttonX.pressed];
        [s setButton:MKRetroButtonY pressed:gamepad.buttonY.pressed];
        [s setButton:MKRetroButtonL pressed:gamepad.leftShoulder.pressed];
        [s setButton:MKRetroButtonR pressed:gamepad.rightShoulder.pressed];
        [s setButton:MKRetroButtonL2 pressed:gamepad.leftTrigger.pressed];
        [s setButton:MKRetroButtonR2 pressed:gamepad.rightTrigger.pressed];
        [s setButton:MKRetroButtonUp pressed:gamepad.dpad.up.pressed];
        [s setButton:MKRetroButtonDown pressed:gamepad.dpad.down.pressed];
        [s setButton:MKRetroButtonLeft pressed:gamepad.dpad.left.pressed];
        [s setButton:MKRetroButtonRight pressed:gamepad.dpad.right.pressed];
        [s setButton:MKRetroButtonStart pressed:gamepad.buttonMenu.pressed];
        [s setButton:MKRetroButtonSelect pressed:gamepad.buttonOptions.pressed];
        // Stick clicks (DualShock 2 L3/R3 on PS2; harmless elsewhere).
        [s setButton:MKRetroButtonL3 pressed:gamepad.leftThumbstickButton.pressed];
        [s setButton:MKRetroButtonR3 pressed:gamepad.rightThumbstickButton.pressed];
        [s setAnalogX:gamepad.leftThumbstick.xAxis.value
                    y:-gamepad.leftThumbstick.yAxis.value rightStick:NO];
        [s setAnalogX:gamepad.rightThumbstick.xAxis.value
                    y:-gamepad.rightThumbstick.yAxis.value rightStick:YES];
    };
}

#pragma mark - Menu

- (void)showMenu {
    self.session.paused = YES;
    __weak typeof(self) weakSelf = self;
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:self.system.displayName
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.resume", nil)
        style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
            weakSelf.session.paused = NO;
        }]];
    for (NSInteger slot = 1; slot <= 5; slot++) {
        NSString *saveTitle = [NSString stringWithFormat:
            NSLocalizedString(@"retro.saveSlot", nil), (long)slot];
        [menu addAction:[UIAlertAction actionWithTitle:saveTitle
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                NSError *e = nil;
                [weakSelf.session saveStateToSlot:slot error:&e];
                weakSelf.session.paused = NO;
            }]];
        if ([self.session stateExistsForSlot:slot]) {
            NSString *loadTitle = [NSString stringWithFormat:
                NSLocalizedString(@"retro.loadSlot", nil), (long)slot];
            [menu addAction:[UIAlertAction actionWithTitle:loadTitle
                style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                    NSError *e = nil;
                    [weakSelf.session loadStateFromSlot:slot error:&e];
                    weakSelf.session.paused = NO;
                }]];
        }
    }
    for (NSNumber *speed in @[@0.5, @1.0, @2.0, @3.0, @5.0]) {
        NSString *title = [NSString stringWithFormat:
            NSLocalizedString(@"retro.speed", nil), speed.doubleValue];
        [menu addAction:[UIAlertAction actionWithTitle:title
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                weakSelf.session.speedMultiplier = speed.doubleValue;
                weakSelf.session.paused = NO;
            }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.cheats", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            if (weakSelf.system.isPS2) {
                // ARMSX2's retro_cheat_set is a no-op upstream; PS2
                // cheats are .pnach files the core loads itself from
                // Documents/Systems/ps2/system/pcsx2/cheats/. Say so
                // instead of showing a .cht UI that would do nothing.
                UIAlertController *note = [UIAlertController
                    alertControllerWithTitle:NSLocalizedString(@"retro.cheats", nil)
                    message:NSLocalizedString(@"retro.ps2Cheats", nil)
                    preferredStyle:UIAlertControllerStyleAlert];
                [note addAction:[UIAlertAction
                    actionWithTitle:NSLocalizedString(@"common.ok", nil)
                    style:UIAlertActionStyleDefault
                    handler:^(__unused UIAlertAction *act) {
                        weakSelf.session.paused = NO;
                    }]];
                [weakSelf presentViewController:note animated:YES completion:nil];
            } else {
                [weakSelf showCheats];
            }
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.swapAB", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
            [d setBool:![d boolForKey:@"MKRetroSwapAB"] forKey:@"MKRetroSwapAB"];
            weakSelf.session.paused = NO;
        }]];
    // PS2: no lockstep netplay (core is multi-threaded, states are
    // ~68 MiB, native online is DEV9) and no rewind (upstream reports
    // rewind unsupported; serialize size exceeds the host ring cap).
    // Offering either would be a control that does nothing.
    if (!self.system.isPS2) {
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.netplayHost", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf restartWithNetplayHost:YES address:nil];
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.netplayJoin", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            UIAlertController *prompt = [UIAlertController
                alertControllerWithTitle:NSLocalizedString(@"retro.netplayJoin", nil)
                message:NSLocalizedString(@"retro.netplayAddress", nil)
                preferredStyle:UIAlertControllerStyleAlert];
            [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) {
                field.placeholder = @"192.168.1.10";
                field.keyboardType = UIKeyboardTypeDecimalPad;
            }];
            [prompt addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.ok", nil)
                style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
                    [weakSelf restartWithNetplayHost:NO
                        address:prompt.textFields.firstObject.text];
                }]];
            [prompt addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.cancel", nil)
                style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
                    weakSelf.session.paused = NO;
                }]];
            [weakSelf presentViewController:prompt animated:YES completion:nil];
        }]];
    } // !isPS2 (netplay)
    if (self.session.discCount > 1) {
        for (NSUInteger disc = 0; disc < self.session.discCount; disc++) {
            NSString *title = [NSString stringWithFormat:
                NSLocalizedString(@"retro.discSwap", nil), (unsigned long)disc + 1];
            if (disc == self.session.currentDisc) title = [@"✓ " stringByAppendingString:title];
            [menu addAction:[UIAlertAction actionWithTitle:title
                style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                    [weakSelf.session swapToDisc:disc];
                    weakSelf.session.paused = NO;
                }]];
        }
    }
    if (!self.system.isPS2) {
    [menu addAction:[UIAlertAction
        actionWithTitle:NSLocalizedString(weakSelf.session.rewindEnabled
            ? @"retro.rewindOff" : @"retro.rewindOn", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            weakSelf.session.rewindEnabled = !weakSelf.session.rewindEnabled;
            weakSelf.session.paused = NO;
        }]];
    if (self.session.rewindEnabled) {
        [menu addAction:[UIAlertAction
            actionWithTitle:NSLocalizedString(@"retro.rewindStep", nil)
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [weakSelf.session rewindStep];
                weakSelf.session.paused = NO;
            }]];
    }
    } // !isPS2 (rewind)
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.filter", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
            NSInteger mode = ([d integerForKey:@"MKRetroFilter"] + 1) % 3;
            [d setInteger:mode forKey:@"MKRetroFilter"];
            [weakSelf applyFilter];
            weakSelf.session.paused = NO;
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.skinImport", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf importSkin];
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"play.editLayout", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf enterLayoutEditing];
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"layout.reset", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf resetControllerLayout];
            weakSelf.session.paused = NO;
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.reset", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf.session resetGame];
            weakSelf.session.paused = NO;
        }]];
    [menu addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.quit", nil)
        style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
            [weakSelf quit];
        }]];
    menu.popoverPresentationController.sourceView = self.view;
    menu.popoverPresentationController.sourceRect =
        CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2, 1, 1);
    [self presentViewController:menu animated:YES completion:nil];
}


#pragma mark - Cheats (all systems, libretro .cht format)

- (NSURL *)cheatFileURL {
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
        inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [[base URLByAppendingPathComponent:@"Systems" isDirectory:YES]
        URLByAppendingPathComponent:self.system.identifier isDirectory:YES];
    dir = [dir URLByAppendingPathComponent:@"cheats" isDirectory:YES];
    [NSFileManager.defaultManager createDirectoryAtURL:dir
        withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *name = [self.gameURL.lastPathComponent.stringByDeletingPathExtension
        stringByAppendingPathExtension:@"json"];
    return [dir URLByAppendingPathComponent:name];
}
- (void)loadCheats {
    NSData *data = [NSData dataWithContentsOfURL:self.cheatFileURL];
    NSArray *saved = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    self.cheats = saved ? [saved mutableCopy] : [NSMutableArray array];
    [self applyAllCheats];
}
- (void)saveCheats {
    NSData *data = [NSJSONSerialization dataWithJSONObject:self.cheats options:0 error:nil];
    [data writeToURL:self.cheatFileURL atomically:YES];
}
- (void)applyAllCheats {
    NSUInteger i = 0;
    for (NSDictionary *cheat in self.cheats) {
        [self.session applyCheatCode:cheat[@"code"]
                             enabled:[cheat[@"enabled"] boolValue] index:i++];
    }
}
- (void)importCheatsTapped {
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (objc_getAssociatedObject(controller, "mkSkin")) {
        NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
            inDomains:NSUserDomainMask].firstObject;
        NSURL *dir = [[base URLByAppendingPathComponent:@"Systems" isDirectory:YES]
            URLByAppendingPathComponent:self.system.identifier isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:dir
            withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL *dest = [dir URLByAppendingPathComponent:@"skin.png"];
        [NSFileManager.defaultManager removeItemAtURL:dest error:nil];
        [NSFileManager.defaultManager copyItemAtURL:urls.firstObject toURL:dest error:nil];
        [self applySavedSkin];
        self.session.paused = NO;
        return;
    }
    NSString *text = [NSString stringWithContentsOfURL:urls.firstObject
        encoding:NSUTF8StringEncoding error:nil];
    if (!text) { self.session.paused = NO; return; }
    // libretro .cht: cheatN_desc = "...", cheatN_code = "...", cheatN_enable = true
    NSMutableDictionary<NSNumber *, NSMutableDictionary *> *parsed = [NSMutableDictionary dictionary];
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"cheat(\\d+)_(desc|code|enable)\\s*=\\s*\"?([^\"]*)\"?"
        options:0 error:nil];
    [re enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length)
        usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags f, BOOL *stop) {
        NSNumber *idx = @([[text substringWithRange:[m rangeAtIndex:1]] integerValue]);
        NSString *field = [text substringWithRange:[m rangeAtIndex:2]];
        NSString *value = [text substringWithRange:[m rangeAtIndex:3]];
        NSMutableDictionary *entry = parsed[idx] ?: [NSMutableDictionary dictionary];
        if ([field isEqualToString:@"desc"]) entry[@"desc"] = value;
        else if ([field isEqualToString:@"code"]) entry[@"code"] = value;
        else entry[@"enabled"] = @([value isEqualToString:@"true"]);
        parsed[idx] = entry;
    }];
    if (parsed.count == 0 && text.length) {
        // Plain code list: one code per line.
        for (NSString *line in [text componentsSeparatedByCharactersInSet:
                 NSCharacterSet.newlineCharacterSet]) {
            NSString *code = [line stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceCharacterSet];
            if (code.length)
                [self.cheats addObject:@{@"desc": code, @"code": code, @"enabled": @YES}];
        }
    } else {
        for (NSNumber *idx in [parsed.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            NSDictionary *entry = parsed[idx];
            if (entry[@"code"])
                [self.cheats addObject:@{@"desc": entry[@"desc"] ?: entry[@"code"],
                                          @"code": entry[@"code"],
                                          @"enabled": entry[@"enabled"] ?: @NO}];
        }
    }
    [self saveCheats];
    [self applyAllCheats];
    self.session.paused = NO;
}
- (void)applyFilter {
    // 0 nearest (sharp pixels), 1 linear, 2 linear + scanline overlay.
    NSInteger mode = [NSUserDefaults.standardUserDefaults integerForKey:@"MKRetroFilter"];
    self.metalLayer.magnificationFilter =
        mode == 0 ? kCAFilterNearest : kCAFilterLinear;
    UIView *scan = [self.view viewWithTag:9100];
    if (mode == 2 && !scan) {
        scan = [UIView new];
        scan.tag = 9100;
        scan.userInteractionEnabled = NO;
        scan.backgroundColor = [UIColor colorWithWhite:0 alpha:0.18];
        [self.view insertSubview:scan aboveSubview:self.debugLabel];
    }
    scan.hidden = mode != 2;
    scan.frame = self.metalLayer.frame;
}
- (void)importSkin {
    // Skin = background image behind the controls (user-supplied;
    // no bundled third-party skins). Stored per system.
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeImage] asCopy:YES];
    picker.delegate = self;
    objc_setAssociatedObject(picker, "mkSkin", @YES, OBJC_ASSOCIATION_RETAIN);
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)applySavedSkin {
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
        inDomains:NSUserDomainMask].firstObject;
    NSURL *url = [[[base URLByAppendingPathComponent:@"Systems" isDirectory:YES]
        URLByAppendingPathComponent:self.system.identifier isDirectory:YES]
        URLByAppendingPathComponent:@"skin.png"];
    UIImage *image = [UIImage imageWithContentsOfFile:url.path];
    if (!image) return;
    UIImageView *bg = [[UIImageView alloc] initWithImage:image];
    bg.frame = self.view.bounds;
    bg.contentMode = UIViewContentModeScaleAspectFill;
    bg.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view insertSubview:bg atIndex:0];
}

- (void)showCheats {
    UIAlertController *sheet = [UIAlertController
        alertControllerWithTitle:NSLocalizedString(@"retro.cheats", nil)
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) weakSelf = self;
    NSUInteger i = 0;
    for (NSDictionary *cheat in self.cheats) {
        NSUInteger index = i++;
        NSString *mark = [cheat[@"enabled"] boolValue] ? @"✓ " : @"";
        [sheet addAction:[UIAlertAction
            actionWithTitle:[mark stringByAppendingString:cheat[@"desc"]]
            style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                NSMutableDictionary *entry = [weakSelf.cheats[index] mutableCopy];
                entry[@"enabled"] = @(![entry[@"enabled"] boolValue]);
                weakSelf.cheats[index] = entry;
                [weakSelf saveCheats];
                [weakSelf applyAllCheats];
                weakSelf.session.paused = NO;
            }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"retro.cheatImport", nil)
        style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [weakSelf importCheatsTapped];
        }]];
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"common.cancel", nil)
        style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
            weakSelf.session.paused = NO;
        }]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect =
        CGRectMake(self.view.bounds.size.width/2, self.view.bounds.size.height/2, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - JP/US A-B swap, keyboard, layout editing

- (BOOL)swapAB {
    return [NSUserDefaults.standardUserDefaults boolForKey:@"MKRetroSwapAB"];
}
- (MKRetroButton)mappedButton:(MKRetroButton)button {
    if (!self.swapAB) return button;
    if (button == MKRetroButtonA) return MKRetroButtonB;
    if (button == MKRetroButtonB) return MKRetroButtonA;
    if (button == MKRetroButtonX) return MKRetroButtonY;
    if (button == MKRetroButtonY) return MKRetroButtonX;
    return button;
}
- (BOOL)canBecomeFirstResponder { return YES; }
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    for (UIPress *press in presses) {
        MKRetroButton b = [self buttonForKey:press.key];
        if ((NSInteger)b >= 0) [self.session setButton:[self mappedButton:b] pressed:YES];
    }
}
- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    for (UIPress *press in presses) {
        MKRetroButton b = [self buttonForKey:press.key];
        if ((NSInteger)b >= 0) [self.session setButton:[self mappedButton:b] pressed:NO];
    }
}
- (MKRetroButton)buttonForKey:(UIKey *)key {
    // Default keyboard map (remappable via MKRetroKeyMap defaults dict:
    // key character -> retro button index).
    NSDictionary *custom = [NSUserDefaults.standardUserDefaults
        dictionaryForKey:@"MKRetroKeyMap"];
    NSNumber *mapped = custom[key.charactersIgnoringModifiers.lowercaseString ?: @""];
    if (mapped) return (MKRetroButton)mapped.integerValue;
    switch (key.keyCode) {
        case UIKeyboardHIDUsageKeyboardUpArrow: return MKRetroButtonUp;
        case UIKeyboardHIDUsageKeyboardDownArrow: return MKRetroButtonDown;
        case UIKeyboardHIDUsageKeyboardLeftArrow: return MKRetroButtonLeft;
        case UIKeyboardHIDUsageKeyboardRightArrow: return MKRetroButtonRight;
        case UIKeyboardHIDUsageKeyboardReturnOrEnter: return MKRetroButtonStart;
        case UIKeyboardHIDUsageKeyboardRightShift:
        case UIKeyboardHIDUsageKeyboardLeftShift: return MKRetroButtonSelect;
        default: break;
    }
    NSString *c = key.charactersIgnoringModifiers.lowercaseString;
    if ([c isEqualToString:@"z"]) return MKRetroButtonB;
    if ([c isEqualToString:@"x"]) return MKRetroButtonA;
    if ([c isEqualToString:@"a"]) return MKRetroButtonY;
    if ([c isEqualToString:@"s"]) return MKRetroButtonX;
    if ([c isEqualToString:@"q"]) return MKRetroButtonL;
    if ([c isEqualToString:@"w"]) return MKRetroButtonR;
    return (MKRetroButton)-1;
}
- (void)buttonDragged:(UIGestureRecognizer *)gesture {
    // Long-press (or two-finger pan, or any drag in layout-edit mode)
    // repositions a control; the normalized offset is persisted per
    // system + orientation via MKPrefs.
    UIView *button = gesture.view;
    if ([gesture isKindOfClass:UILongPressGestureRecognizer.class]) {
        UILongPressGestureRecognizer *press = (UILongPressGestureRecognizer *)gesture;
        if (press.state == UIGestureRecognizerStateBegan) {
            if ([button isKindOfClass:UIButton.class])
                [self buttonUp:(UIButton *)button];
            return;
        }
        if (press.state != UIGestureRecognizerStateChanged &&
            press.state != UIGestureRecognizerStateEnded) return;
        CGPoint point = [press locationInView:self.view];
        button.center = point;
    } else {
        UIPanGestureRecognizer *pan = (UIPanGestureRecognizer *)gesture;
        CGPoint t = [pan translationInView:self.view];
        button.center = CGPointMake(button.center.x + t.x, button.center.y + t.y);
        [pan setTranslation:CGPointZero inView:self.view];
    }
    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled)
        [self saveLayoutForControl:button];
}


- (void)restartWithNetplayHost:(BOOL)host address:(NSString *)address {
    // Netplay is lockstep from frame 0, so the game restarts with the
    // connection established before the core loads.
    [self.session stop];
    self.session = [[MKLibretroSession alloc] initWithSystem:self.system gameURL:self.gameURL];
    __weak typeof(self) weakSelf = self;
    self.session.onFrame = ^(NSData *bgra, NSUInteger w, NSUInteger h) {
        [weakSelf presentFrame:bgra width:w height:h];
    };
    self.session.onAudio = ^(NSData *pcm, NSUInteger frames) {
        [weakSelf enqueueAudio:pcm];
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        BOOL connected = host
            ? [weakSelf.session hostNetplayOnPort:55435 error:&error]
            : [weakSelf.session joinNetplayAtHost:address port:55435 error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!connected) {
                [weakSelf startSession];
                return;
            }
            NSError *startError = nil;
            if ([weakSelf.session startWithError:&startError])
                [weakSelf loadCheats];
        });
    });
}

- (void)quit {
    [self.session stop];
    [self.audioEngine stop];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)dealloc {
    [_session stop];
    [_audioEngine stop];
}

@end
